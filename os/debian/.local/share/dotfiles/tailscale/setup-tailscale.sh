#!/usr/bin/env bash
# os/debian/.local/share/dotfiles/tailscale/setup-tailscale.sh
#
# Purpose:
#   Install Tailscale, apply preferences, and optionally close the machine to
#   everything except the tailnet.
#
# Firewall safety:
#   `firewall apply` loads the rules and schedules an undo in 10 minutes.
#   /etc/nftables.conf is only written by `firewall confirm`, so a reboot or a
#   lockout before then brings back the previous rules.

set -euo pipefail

# Resolve symlinks first, because GNU Stow links this file into $HOME.
SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/../../../../../.." && pwd)"

# shellcheck source=/dev/null
source "$REPO_DIR/scripts/source.sh"
for lib in args run os; do
  # shellcheck source=/dev/null
  source "$REPO_DIR/scripts/lib/$lib.sh"
done

CONFIG_FILE="/etc/default/dotfiles-tailscale"
CONFIG_EXAMPLE="$SCRIPT_DIR/dotfiles-tailscale.conf.example"
RULES_TEMPLATE="$SCRIPT_DIR/nftables.conf.template"
NFTABLES_CONF="/etc/nftables.conf"
CANDIDATE_RULES="/etc/dotfiles/tailnet-firewall.nft"
UNDO_UNIT="dotfiles-fw-undo"
UNDO_MINUTES=10

usage() {
  cat << USAGE
${BOLD}Usage:${RESET}
  ${GREEN}setup-tailscale.sh${RESET} ${BLUE}[options] <command>${RESET}

${BOLD}Commands:${RESET}
  ${BLUE}setup${RESET}             Install Tailscale if missing, log in, and apply preferences
  ${BLUE}firewall apply${RESET}    Allow only tailnet traffic, undone after $UNDO_MINUTES minutes unless confirmed
  ${BLUE}firewall confirm${RESET}  Keep the applied firewall, including after reboots

${BOLD}Options:${RESET}
$(print_common_flags_help)

Settings: $CONFIG_FILE
USAGE
}

die() {
  log_error "$*"
  exit 1
}

tailscale_state() {
  local json
  json="$(tailscale status --json 2>/dev/null)" || true
  sed -n 's/^[[:space:]]*"BackendState": "\([^"]*\)".*/\1/p' <<< "$json" | head -n 1
}

# --- Settings ---------------------------------------------------------------

is_mac_address() {
  [[ "$1" =~ ^([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}$ ]]
}

is_random_mac() {
  # Locally administered addresses have 2, 6, a or e as their second digit.
  # Phones and laptops use these for "private Wi-Fi addresses".
  [[ "$1" =~ ^[0-9A-Fa-f][26AEae]: ]]
}

existing_recovery_macs() {
  # Print the MAC addresses already allowed by an nftables file.
  local file="$1"
  [[ -r "$file" ]] || return 0
  sed -nE 's/^[^#]*ether saddr (([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}).*/\1/p' "$file" \
    | sort -u | paste -sd ' ' -
}

ensure_config() {
  if [[ -f "$CONFIG_FILE" ]]; then return 0; fi

  local macs tmp
  macs="$(existing_recovery_macs "$NFTABLES_CONF")"
  tmp="$(mktemp)"
  sed "s/^FIREWALL_RECOVERY_MACS=.*/FIREWALL_RECOVERY_MACS=\"$macs\"/" "$CONFIG_EXAMPLE" > "$tmp"
  run_cmd_as_root install -D -m 0644 "$tmp" "$CONFIG_FILE"
  if [[ "$DRY_RUN" == "true" ]]; then
    # shellcheck source=/dev/null
    source "$tmp"
  fi
  rm -f "$tmp"
  log_success "Created $CONFIG_FILE"
  if [[ -n "$macs" ]]; then
    log_info "Kept the recovery devices from your current firewall: $macs"
  fi
}

load_config() {
  ensure_config
  if [[ -f "$CONFIG_FILE" ]]; then
    # shellcheck source=/dev/null
    source "$CONFIG_FILE"
  fi
  : "${TAILSCALE_ACCEPT_DNS:=true}"
  : "${TAILSCALE_AUTO_UPDATE:=true}"
  : "${FIREWALL_LAN_INTERFACES:=wlan0 eth0}"
  : "${FIREWALL_RECOVERY_MACS:=}"
}

# --- Setup ------------------------------------------------------------------

install_tailscale() {
  if command -v tailscale >/dev/null 2>&1; then
    log_info "Tailscale is already installed"
    return 0
  fi

  local distro codename base tmp
  distro="$(get_os_release_field ID)"
  codename="$(get_os_release_field VERSION_CODENAME)"
  base="https://pkgs.tailscale.com/stable/$distro/$codename"
  need_cmd curl

  log_info "Installing Tailscale from its apt repository..."
  tmp="$(mktemp)"
  run_cmd curl -fsSL -o "$tmp" "$base.noarmor.gpg"
  run_cmd_as_root install -D -m 0644 "$tmp" /usr/share/keyrings/tailscale-archive-keyring.gpg
  run_cmd curl -fsSL -o "$tmp" "$base.tailscale-keyring.list"
  run_cmd_as_root install -D -m 0644 "$tmp" /etc/apt/sources.list.d/tailscale.list
  rm -f "$tmp"
  run_cmd_as_root apt update
  run_cmd_as_root apt install -y tailscale
  run_cmd_as_root systemctl enable --now tailscaled
}

setup_tailscale() {
  load_config
  install_tailscale

  if [[ "$(tailscale_state)" != "Running" ]]; then
    log_info "Connecting. If a link appears, open it in a browser to log in."
    run_cmd_as_root tailscale up
  fi

  log_info "Applying Tailscale preferences..."
  run_cmd_as_root tailscale set \
    "--accept-dns=$TAILSCALE_ACCEPT_DNS" \
    "--auto-update=$TAILSCALE_AUTO_UPDATE"
  log_success "Tailscale is set up"
  log_info "To close this machine to everything but your tailnet, run: setup-tailscale.sh firewall apply"
}

# --- Firewall ---------------------------------------------------------------

quoted_list() {
  # wlan0 eth0 -> "wlan0", "eth0"
  local item out=""
  for item in "$@"; do out+="${out:+, }\"$item\""; done
  printf '%s' "$out"
}

render_firewall() {
  # Print the rules for FIREWALL_LAN_INTERFACES and FIREWALL_RECOVERY_MACS.
  local interface mac interfaces macs="" recovery line
  local -a interface_list=() mac_list=()
  read -r -a interface_list <<< "$FIREWALL_LAN_INTERFACES"
  read -r -a mac_list <<< "$FIREWALL_RECOVERY_MACS"

  if [[ ${#interface_list[@]} -eq 0 ]]; then
    log_error "FIREWALL_LAN_INTERFACES is empty in $CONFIG_FILE"
    return 1
  fi
  for interface in "${interface_list[@]}"; do
    if [[ ! "$interface" =~ ^[A-Za-z0-9._-]{1,15}$ ]]; then
      log_error "Not a valid interface name: $interface"
      return 1
    fi
  done
  interfaces="$(quoted_list "${interface_list[@]}")"

  recovery=$'\t\t# No LAN recovery devices configured'
  if [[ ${#mac_list[@]} -gt 0 ]]; then
    for mac in "${mac_list[@]}"; do
      if ! is_mac_address "$mac"; then
        log_error "Not a valid MAC address: $mac"
        return 1
      fi
      macs+="${macs:+, }$mac"
    done
    recovery=$'\t\t# Recovery devices: SSH plus <hostname>.local lookup\n'
    recovery+=$'\t\t'"iifname { $interfaces } ether saddr { $macs } tcp dport 22 accept"$'\n'
    recovery+=$'\t\t'"iifname { $interfaces } ether saddr { $macs } udp dport 5353 accept"
  fi

  while IFS= read -r line; do
    if [[ "$line" == "@@RECOVERY_RULES@@" ]]; then
      printf '%s\n' "$recovery"
    else
      printf '%s\n' "${line//@@LAN_INTERFACES@@/$interfaces}"
    fi
  done < "$RULES_TEMPLATE"
}

warn_about_lockout() {
  local mac client
  if [[ -z "${FIREWALL_RECOVERY_MACS// /}" ]]; then
    log_warning "No recovery devices are set. If Tailscale stops working you will need a keyboard and screen."
    log_warning "Add one to FIREWALL_RECOVERY_MACS in $CONFIG_FILE"
  fi
  for mac in $FIREWALL_RECOVERY_MACS; do
    if is_random_mac "$mac"; then
      log_warning "$mac is a private (randomized) address, so it may change and stop working for recovery."
      log_warning "Turn off the private Wi-Fi address on that device for your home network, then update $CONFIG_FILE"
    fi
  done

  client="${SSH_CONNECTION:-}"
  client="${client%% *}"
  # Tailscale addresses are 100.64.0.0/10 and fd7a:115c:a1e0::/48.
  if [[ -n "$client" && ! "$client" =~ ^100\.(6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])\. && "$client" != fd7a:115c:a1e0:* ]]; then
    log_warning "You are connected over the LAN, not Tailscale. New LAN connections will only work from recovery devices."
  fi
}

undo_command() {
  # Shell command that puts back whatever /etc/nftables.conf already had.
  # Debian's stock file flushes every table, including Tailscale's, so it is
  # only reloaded if it holds an earlier version of these rules.
  printf '%s' "/usr/sbin/nft delete table inet tailnet_only;" \
    " if systemctl -q is-enabled nftables && grep -q tailnet_only $NFTABLES_CONF;" \
    " then /usr/sbin/nft -f $NFTABLES_CONF; fi"
}

undo_is_pending() {
  systemctl is-active --quiet "$UNDO_UNIT.timer"
}

firewall_apply() {
  load_config
  command -v tailscale >/dev/null 2>&1 || die "Tailscale is not installed. Run: setup-tailscale.sh setup"
  [[ "$(tailscale_state)" == "Running" && -d /sys/class/net/tailscale0 ]] \
    || die "Tailscale is not connected, so this would lock you out. Run: setup-tailscale.sh setup"

  if [[ ! -x /usr/sbin/nft ]]; then
    run_cmd_as_root apt install -y nftables
  fi

  local tmp
  tmp="$(mktemp)"
  if ! render_firewall > "$tmp"; then
    rm -f "$tmp"
    exit 1
  fi
  warn_about_lockout
  confirm_or_exit "Apply the tailnet-only firewall?"

  run_cmd_as_root /usr/sbin/nft -c -f "$tmp"
  run_cmd_as_root install -D -m 0644 "$tmp" "$CANDIDATE_RULES"
  rm -f "$tmp"

  # Schedule the undo before loading anything.
  if undo_is_pending; then
    run_cmd_as_root systemctl stop "$UNDO_UNIT.timer"
  fi
  run_cmd_as_root systemd-run --collect --unit="$UNDO_UNIT" \
    --on-active="${UNDO_MINUTES}min" --timer-property=AccuracySec=1s \
    /bin/sh -c "$(undo_command)"
  run_cmd_as_root /usr/sbin/nft -f "$CANDIDATE_RULES"

  log_success "Firewall on. It undoes itself in $UNDO_MINUTES minutes."
  log_info "Open a NEW SSH session over Tailscale. If it works, run: setup-tailscale.sh firewall confirm"
}

firewall_confirm() {
  if [[ "$DRY_RUN" != "true" ]] && ! undo_is_pending; then
    die "Nothing to confirm. Run 'firewall apply' first, then confirm within $UNDO_MINUTES minutes."
  fi

  if [[ -f "$NFTABLES_CONF" && ! -f "$NFTABLES_CONF.orig" ]]; then
    run_cmd_as_root cp -a "$NFTABLES_CONF" "$NFTABLES_CONF.orig"
  fi
  run_cmd_as_root install -m 0755 "$CANDIDATE_RULES" "$NFTABLES_CONF"
  run_cmd_as_root systemctl enable --now nftables
  # Last, so any failure above still leaves the undo in place.
  run_cmd_as_root systemctl stop "$UNDO_UNIT.timer"
  run_cmd_as_root /usr/sbin/nft list table inet tailnet_only
  log_success "The firewall will now load at every boot"
}

main() {
  local arg
  local -a flags=() words=()
  for arg in "$@"; do
    case "$arg" in
      -*) flags+=("$arg") ;;
      *)  words+=("$arg") ;;
    esac
  done
  parse_common_flags "${flags[@]+"${flags[@]}"}"

  if [[ "$SHOW_HELP" == "true" ]]; then usage; exit 0; fi
  if [[ ${#REMAINING_ARGS[@]} -gt 0 ]]; then
    log_error "Unknown option: ${REMAINING_ARGS[0]}"
    usage
    exit 1
  fi
  require_debian

  case "${words[*]:-}" in
    setup)              setup_tailscale ;;
    "firewall apply")   firewall_apply ;;
    "firewall confirm") firewall_confirm ;;
    "")                 usage ;;
    *)
      log_error "Unknown command: ${words[*]}"
      usage
      exit 1
      ;;
  esac
}

# Allow tests to source this file without running it.
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  main "$@"
fi
