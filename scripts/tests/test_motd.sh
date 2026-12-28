#!/usr/bin/env bash
# scripts/tests/test_motd.sh -- Debian login message

# shellcheck disable=SC1091
source "$(dirname "${BASH_SOURCE[0]}")/test_helper.sh"

printf 'test_motd.sh\n'

MOTD="$REPO_DIR/os/debian/.local/share/dotfiles/motd/dotfiles-debian-motd"
EXAMPLE="$REPO_DIR/os/debian/.local/share/dotfiles/motd/dotfiles-motd.conf.example"

# test_lint.sh only covers *.sh files.
if command -v shellcheck >/dev/null 2>&1; then
  assert_success "shellcheck: dotfiles-debian-motd" shellcheck -S warning "$MOTD"
fi

if [[ "$(uname -s)" != "Linux" ]]; then
  printf '  [SKIP] the login message needs Linux\n'
  test_summary
  exit $?
fi

WORK="$(mktemp -d "${TMPDIR:-/tmp}/test-motd.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

call() {
  # Run one function from the renderer with colors set by MOTD_COLOR.
  DOTFILES_MOTD_CONFIG=/dev/null bash -c 'source "$1"; setup_colors; shift; "$@"' _ "$MOTD" "$@"
}
render() {
  # render <config text> [args...]
  printf '%s\n' "$1" > "$WORK/config"; shift
  DOTFILES_MOTD_CONFIG="$WORK/config" bash "$MOTD" "$@"
}

# --- Helpers ---

assert_eq "human_bytes keeps small values" "836B" "$(call human_bytes 836)"
assert_eq "human_bytes scales" "1.5K" "$(call human_bytes 1536)"
assert_eq "human_bytes handles missing values" "n/a" "$(call human_bytes "")"
assert_eq "bar draws and rounds" "███░░░░░░░  30%" "$(call bar 30)"
assert_eq "bar handles missing values" "n/a" "$(call bar "")"
assert_eq "level_color warns" "yellow" "$(call level_color 80 75 90)"
assert_eq "level_color alerts" "red" "$(call level_color 90 75 90)"
assert_eq "throttling bits are explained" "under-voltage, throttled" "$(call describe_throttling 5)"

smart=$'critical_warning\t\t\t: 0\navailable_spare\t\t\t\t: 100%\navailable_spare_threshold\t: 10%\npercentage_used\t\t\t\t: 3%'
assert_eq "SMART fields match by exact name" "100" "$(call smart_field available_spare <<< "$smart")"

logins=$'200.5 pi sshd[2]: Accepted publickey for ana from 10.0.0.2 port 1\n100.5 pi sshd[1]: Accepted publickey for bo from 10.0.0.1 port 1'
assert_eq "the current login is skipped" "100 bo 10.0.0.1" "$(call previous_login 1 <<< "$logins")"

# --- Art and color ---

assert_eq "tags become colors" $'\e[32mleaf\e[0m {x}' "$(MOTD_COLOR=always call render_tags '{green}leaf{reset} {x}')"
assert_eq "tags vanish without color" "leaf {x}" "$(MOTD_COLOR=never call render_tags '{green}leaf{reset} {x}')"

printf '{green}MY-ART{reset}\n' > "$WORK/art.txt"
base="MOTD_SECTIONS=\"memory\"
MOTD_ART_FILE=\"$WORK/art.txt\""
esc=$'\e['
assert_success "custom art is shown" grep -q 'MY-ART' <<< "$(render "$base")"
assert_failure "piped output has no color" grep -qF "$esc" <<< "$(render "$base")"
assert_success "login output has color" grep -qF "$esc" <<< "$(render "$base" --login)"
assert_failure "MOTD_COLOR=never wins at login" grep -qF "$esc" <<< "$(render "$base
MOTD_COLOR=never" --login)"
assert_success "missing art falls back to the boxed header" \
  grep -q 'Welcome back, zoe' <<< "$(render $'MOTD_SECTIONS="memory"\nMOTD_ART_FILE=/nope\nMOTD_OWNER=zoe')"

# --- Sections ---

out="$(render $'MOTD_ART_FILE=none\nMOTD_SECTIONS="disk memory bogus"')"
assert_eq "sections follow the configured order" "Disk Memory" \
  "$(awk '$1 == "Disk" || $1 == "Memory" {print $1}' <<< "$out" | paste -sd ' ' -)"
assert_failure "sections left out are hidden" grep -q 'Services' <<< "$out"

# Every tool missing or failing must still give a complete message.
stub_all="$(printf '%s() { return 1; }\n' timeout have systemctl)"
out="$(DOTFILES_MOTD_CONFIG="$EXAMPLE" bash -c 'source "$1"; eval "$2"; main' _ "$MOTD" "$stub_all" 2>&1)"
code=$?
assert_eq "failing tools don't fail the message" "0" "$code"
assert_success "failing tools show n/a" grep -Eq 'Updates +n/a' <<< "$out"
assert_failure "failing tools print no shell errors" grep -Eq 'line [0-9]+:|command not found' <<< "$out"

test_summary
