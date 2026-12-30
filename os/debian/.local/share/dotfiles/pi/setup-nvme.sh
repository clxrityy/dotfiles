#!/usr/bin/env bash
# os/debian/.local/share/dotfiles/pi/setup-nvme.sh
#
# Purpose:
#   Move a Raspberry Pi from its SD card to an NVMe SSD:
#     1. Clone the running system to the NVMe (this ERASES the NVMe).
#     2. Point the clone at its own partitions and check it.
#     3. Tell the bootloader to try the NVMe first, then USB, then SD.
#
# Safety:
#   - The SD card's filesystems are only read, except that step 3 may stage a
#     bootloader update on its boot partition.
#   - The bootloader is only changed after the clone passes its checks.
#   - Erasing requires typing the device name, even with --force.

set -euo pipefail

# Resolve symlinks first, because GNU Stow links this file into $HOME.
SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/../../../../../.." && pwd)"

# shellcheck source=/dev/null
source "$REPO_DIR/scripts/source.sh"
for lib in args run os pi; do
  # shellcheck source=/dev/null
  source "$REPO_DIR/scripts/lib/$lib.sh"
done

# Filesystem label given to the clone once it has passed its checks.
CLONE_LABEL="nvme-rootfs"
BOOT_DIR="/boot/firmware"

STATUS_ONLY=false
RECLONE=false
MOUNT_DIR=""
WORK_DIR=""

usage() {
  cat << USAGE
${BOLD}Usage:${RESET}
  ${GREEN}setup-nvme.sh${RESET} ${BLUE}[options]${RESET}

${BOLD}Description:${RESET}
  Clone the running SD card system to the NVMe SSD and boot from it.
  ${YELLOW}This erases the NVMe.${RESET} You are asked to type its name first.

${BOLD}Options:${RESET}
$(print_common_flags_help)
  ${BLUE}--status${RESET}        Show the current boot setup and exit
  ${BLUE}--reclone${RESET}       Clone again even if the NVMe already has a finished clone
USAGE
}

# Like run_cmd_as_root, but without logging, so its output can be captured.
as_root() {
  if is_root_user; then "$@"; else sudo "$@"; fi
}

die() {
  log_error "$*"
  exit 1
}

cleanup() {
  if [[ -n "$MOUNT_DIR" ]]; then
    # Only remove the directory once nothing is mounted under it.
    if mountpoint -q "$MOUNT_DIR"; then
      as_root umount -R "$MOUNT_DIR" || log_warning "Could not unmount $MOUNT_DIR"
    fi
    rmdir "$MOUNT_DIR" 2>/dev/null || true
  fi
  if [[ -n "$WORK_DIR" ]]; then rm -rf "$WORK_DIR"; fi
}

list_nvme_disks() {
  lsblk -dnpo NAME,TYPE | awk '$2 == "disk" && $1 ~ /\/nvme/ {print $1}'
}

root_disk() {
  local source parent
  source="$(findmnt -nvo SOURCE /)"
  parent="$(lsblk -npo PKNAME "$source" 2>/dev/null | head -n 1)" || true
  printf '%s' "${parent:-$source}"
}

has_finished_clone() {
  [[ "$(lsblk -nro LABEL "${1}p2" 2>/dev/null)" == "$CLONE_LABEL" ]]
}

print_status() {
  local disk nvme order config
  disk="$(root_disk)"
  config="$(rpi-eeprom-config 2>/dev/null)" || config=""
  order="$(awk -F= '$1 == "BOOT_ORDER" {print $2}' <<< "$config")"

  printf '  %-14s %s\n' "Model" "$(pi_model)"
  printf '  %-14s %s\n' "Running from" "$disk"
  case "$order" in
    *6) printf '  %-14s %s (NVMe first)\n' "Boot order" "$order" ;;
    "") printf '  %-14s %s\n' "Boot order" "unknown" ;;
    *)  printf '  %-14s %s (NVMe is not first)\n' "Boot order" "$order" ;;
  esac
  if grep -q '^PICE_PROBE=' <<< "$config"; then
    log_warning "The bootloader config has PICE_PROBE, a typo for PCIE_PROBE"
  fi

  local found=false
  while IFS= read -r nvme; do
    [[ -n "$nvme" ]] || continue
    found=true
    printf '  %-14s %s\n' "NVMe" "$(lsblk -dnpo NAME,SIZE,MODEL "$nvme")"
    if [[ "$nvme" == "$disk" ]]; then
      printf '  %-14s %s\n' "" "in use as the system disk"
    elif has_finished_clone "$nvme"; then
      printf '  %-14s %s\n' "" "holds a finished clone"
    else
      printf '  %-14s %s\n' "" "no finished clone"
    fi
  done < <(list_nvme_disks)
  if [[ "$found" == false ]]; then
    printf '  %-14s %s\n' "NVMe" "none detected"
  fi
}

find_target_disk() {
  local -a disks=()
  mapfile -t disks < <(list_nvme_disks)

  if [[ ${#disks[@]} -eq 0 ]]; then
    log_error "No NVMe SSD detected. Check the cable, and that $BOOT_DIR/config.txt has: dtparam=pciex1"
    return 1
  fi
  if [[ ${#disks[@]} -gt 1 ]]; then
    log_error "Found more than one NVMe SSD (${disks[*]}). Connect only the one to use."
    return 1
  fi
  printf '%s' "${disks[0]}"
}

check_target() {
  local target="$1" mounts used available
  mounts="$(lsblk -nro MOUNTPOINTS "$target" | tr -s '\n' ' ')"
  if [[ -n "${mounts// /}" ]]; then
    die "$target is in use (${mounts% }). Unmount it first."
  fi

  used="$(df -B1 --output=used / | tail -n 1)"
  available="$(lsblk -bdnro SIZE "$target")"
  # Leave room for the 512M boot partition and filesystem overhead.
  if (( available < used * 11 / 10 + 2 * 1024 ** 3 )); then
    die "$target is too small for the $(( used / 1024 ** 3 ))G in use on /."
  fi
}

confirm_erase() {
  local target="$1" answer=""
  printf '\n'
  lsblk -o NAME,SIZE,FSTYPE,LABEL,MODEL "$target"
  printf '\n'
  log_warning "Everything on $target will be permanently erased."

  if [[ "$DRY_RUN" == "true" ]]; then
    log_info "[DRY-RUN] Would ask you to type: $(basename "$target")"
    return 0
  fi

  # Deliberately ignores --force.
  read -r -p "Type $(basename "$target") to continue: " answer || true
  [[ "$answer" == "$(basename "$target")" ]] || die "Not confirmed. Nothing was changed."
}

partition_layout() {
  # sfdisk input: a 512M boot partition, then root on the rest of the disk.
  # Root needs an explicit start (8192 + 512M in 512-byte sectors), or sfdisk
  # places it in the small gap before the boot partition.
  printf '%s\n' \
    'label: dos' \
    'start=8192, size=1048576, type=c' \
    'start=1056768, type=83'
}

partition_disk() {
  local target="$1"
  log_info "Partitioning $target..."
  partition_layout > "$WORK_DIR/layout.sfdisk"
  run_cmd_as_root wipefs -a "$target"
  run_cmd_as_root sfdisk --wipe always --wipe-partitions always "$target" < "$WORK_DIR/layout.sfdisk"
  run_cmd_as_root udevadm settle
  run_cmd_as_root mkfs.vfat -F 32 -n BOOTFS "${target}p1"
  run_cmd_as_root mkfs.ext4 -q -F -L rootfs "${target}p2"
}

rsync_live() {
  # Exit code 24 means files vanished mid-copy, which is normal on a live system.
  local code=0
  run_cmd_as_root rsync "$@" || code=$?
  [[ "$code" -eq 0 || "$code" -eq 24 ]]
}

copy_system() {
  local target="$1"
  log_info "Copying the system to $target. This can take several minutes..."
  run_cmd_as_root mount "${target}p2" "$MOUNT_DIR"
  # -x stays on the root filesystem, so /proc, /sys, /run and other disks are
  # skipped but their empty mount points are kept. The OS recreates /var/swap.
  rsync_live -aHAXx --numeric-ids --info=progress2 \
    --exclude=/var/swap --exclude='/tmp/*' --exclude=/lost+found \
    / "$MOUNT_DIR/"
  run_cmd_as_root mount "${target}p1" "$MOUNT_DIR$BOOT_DIR"
  # FAT has no owners or permissions to preserve.
  rsync_live -rt --modify-window=2 "$BOOT_DIR/" "$MOUNT_DIR$BOOT_DIR/"
}

update_partition_ids() {
  local target="$1" old_boot old_root file
  log_info "Pointing the clone at its own partitions..."

  if [[ "$DRY_RUN" == "true" ]]; then
    log_info "[DRY-RUN] Would update partition IDs in the clone's etc/fstab and cmdline.txt"
    return 0
  fi

  old_boot="$(as_root blkid -s PARTUUID -o value "$(findmnt -nvo SOURCE "$BOOT_DIR")")"
  old_root="$(as_root blkid -s PARTUUID -o value "$(findmnt -nvo SOURCE /)")"
  NEW_BOOT_ID="$(as_root blkid -s PARTUUID -o value "${target}p1")"
  NEW_ROOT_ID="$(as_root blkid -s PARTUUID -o value "${target}p2")"
  [[ -n "$old_boot" && -n "$old_root" && -n "$NEW_BOOT_ID" && -n "$NEW_ROOT_ID" ]] \
    || die "Could not read the partition IDs."

  for file in /etc/fstab "$BOOT_DIR/cmdline.txt"; do
    pi_replace_partuuids "$old_boot" "$NEW_BOOT_ID" "$old_root" "$NEW_ROOT_ID" \
      < "$MOUNT_DIR$file" > "$WORK_DIR/edited"
    # cp keeps the destination's owner and mode.
    run_cmd_as_root cp --no-preserve=all "$WORK_DIR/edited" "$MOUNT_DIR$file"
  done
}

verify_clone() {
  local target="$1" path
  if [[ "$DRY_RUN" == "true" ]]; then
    log_info "[DRY-RUN] Would check the clone, then label it $CLONE_LABEL"
    return 0
  fi

  log_info "Checking the clone..."
  for path in /etc/fstab /usr/sbin/init "$BOOT_DIR/config.txt" "$BOOT_DIR/cmdline.txt"; do
    as_root test -s "$MOUNT_DIR$path" || die "The clone is missing $path. The boot order was not changed."
  done
  compgen -G "$MOUNT_DIR$BOOT_DIR/kernel*.img" >/dev/null \
    || die "The clone has no kernel. The boot order was not changed."
  grep -q "root=PARTUUID=$NEW_ROOT_ID" "$MOUNT_DIR$BOOT_DIR/cmdline.txt" \
    || die "cmdline.txt on the clone does not point at ${target}p2. The boot order was not changed."
  grep -Eq "^PARTUUID=${NEW_ROOT_ID}[[:space:]]+/[[:space:]]" "$MOUNT_DIR/etc/fstab" \
    || die "fstab on the clone does not mount ${target}p2 as /. The boot order was not changed."
  grep -Eq "^PARTUUID=${NEW_BOOT_ID}[[:space:]]+${BOOT_DIR}[[:space:]]" "$MOUNT_DIR/etc/fstab" \
    || die "fstab on the clone does not mount ${target}p1. The boot order was not changed."

  run_cmd_as_root umount -R "$MOUNT_DIR"
  as_root e2fsck -fn "${target}p2" >/dev/null 2>&1 \
    || die "The clone failed its filesystem check. The boot order was not changed."
  run_cmd_as_root e2label "${target}p2" "$CLONE_LABEL"
  run_cmd_as_root udevadm settle
  log_success "Clone finished and checked"
}

update_bootloader() {
  local current="$WORK_DIR/eeprom-current.conf" wanted="$WORK_DIR/eeprom-wanted.conf" backup
  rpi-eeprom-config > "$current" || die "Could not read the bootloader config."
  grep -q '=' "$current" || die "The bootloader config came back empty."
  pi_eeprom_prefer_nvme < "$current" > "$wanted"

  if cmp -s "$current" "$wanted"; then
    log_info "The bootloader already tries the NVMe first"
    return 0
  fi

  log_info "Bootloader config changes:"
  diff -U0 "$current" "$wanted" | grep -E '^[+-][^+-]' | sed 's/^/    /' || true

  backup="/var/backups/rpi-eeprom-$(date +%Y%m%d_%H%M%S).conf"
  run_cmd_as_root install -m 0644 "$current" "$backup"
  run_cmd_as_root rpi-eeprom-config --apply "$wanted"
  log_success "The bootloader will try NVMe, then USB, then SD (previous config: $backup)"
}

offer_reboot() {
  local answer=""
  log_info "Leave the SD card in as a fallback. If the NVMe hangs while booting, unplug it to start from SD."
  if [[ "$DRY_RUN" == "true" ]]; then return 0; fi

  # Deliberately ignores --force, which should not reboot a machine unasked.
  read -r -p "Reboot now? (y/n): " answer || true
  if [[ "$answer" =~ ^[Yy] ]]; then
    run_cmd_as_root systemctl reboot
  else
    log_info "Reboot when you are ready: sudo reboot"
  fi
}

main() {
  local arg target disk cmd
  local -a common=()
  for arg in "$@"; do
    case "$arg" in
      --status)  STATUS_ONLY=true ;;
      --reclone) RECLONE=true ;;
      *)         common+=("$arg") ;;
    esac
  done
  parse_common_flags "${common[@]+"${common[@]}"}"

  if [[ "$SHOW_HELP" == "true" ]]; then usage; exit 0; fi
  if [[ ${#REMAINING_ARGS[@]} -gt 0 ]]; then
    log_error "Unknown option: ${REMAINING_ARGS[0]}"
    usage
    exit 1
  fi

  require_debian
  is_raspberry_pi || die "This script is for Raspberry Pi only."
  for cmd in lsblk findmnt rpi-eeprom-config; do need_cmd "$cmd" || exit 1; done

  if [[ "$STATUS_ONLY" == true ]]; then print_status; exit 0; fi

  pi_supports_nvme_boot "$(pi_model)" || die "This model cannot boot from NVMe: $(pi_model)"
  disk="$(root_disk)"
  if [[ "$disk" == /dev/nvme* ]]; then
    log_success "Already running from the NVMe ($disk). Nothing to do."
    exit 0
  fi
  [[ "$disk" == /dev/mmcblk* ]] || die "Expected to be running from an SD card, but / is on $disk."
  mountpoint -q "$BOOT_DIR" || die "$BOOT_DIR is not mounted."
  for cmd in rsync sfdisk wipefs mkfs.vfat mkfs.ext4 e2fsck e2label blkid; do
    PATH="$PATH:/usr/sbin:/sbin" need_cmd "$cmd" || exit 1
  done

  target="$(find_target_disk)" || exit 1

  trap cleanup EXIT
  WORK_DIR="$(mktemp -d)"
  MOUNT_DIR="$(mktemp -d)"

  if [[ "$RECLONE" == false ]] && has_finished_clone "$target"; then
    log_info "$target already holds a finished clone, so only the boot order needs checking."
    log_info "Changes made on the SD card since then are not on it. Use --reclone to copy again."
  else
    check_target "$target"
    confirm_erase "$target"
    partition_disk "$target"
    copy_system "$target"
    update_partition_ids "$target"
    verify_clone "$target"
  fi

  update_bootloader
  offer_reboot
}

# Allow tests to source this file without running it.
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  main "$@"
fi
