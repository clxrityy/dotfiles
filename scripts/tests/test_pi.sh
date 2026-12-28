#!/usr/bin/env bash
# scripts/tests/test_pi.sh -- Raspberry Pi boot edits and the Tailscale firewall

# shellcheck disable=SC1091
source "$(dirname "${BASH_SOURCE[0]}")/test_helper.sh"
source "$LIB_DIR/pi.sh"

printf 'test_pi.sh\n'

WORK="$(mktemp -d "${TMPDIR:-/tmp}/test-pi.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

# --- Detection ---

printf 'Raspberry Pi 5 Model B Rev 1.0\0' > "$WORK/model"
assert_eq "pi_model drops the trailing NUL" "Raspberry Pi 5 Model B Rev 1.0" "$(pi_model "$WORK/model")"
assert_success "is_raspberry_pi accepts a Pi" is_raspberry_pi "$WORK/model"
assert_failure "is_raspberry_pi rejects a missing model file" is_raspberry_pi "$WORK/none"
assert_success "Pi 5 supports NVMe boot" pi_supports_nvme_boot "Raspberry Pi 5 Model B Rev 1.0"
assert_failure "Pi 4 B does not support NVMe boot" pi_supports_nvme_boot "Raspberry Pi 4 Model B Rev 1.4"

# --- Bootloader config ---

eeprom=$'[all]\nBOOT_UART=1\nBOOT_ORDER=0xf461\nPICE_PROBE=1'
assert_eq "prefer_nvme fixes the typo and boot order" \
  $'[all]\nBOOT_UART=1\nBOOT_ORDER=0xf146\nPCIE_PROBE=1' \
  "$(pi_eeprom_prefer_nvme <<< "$eeprom")"
assert_eq "prefer_nvme changes nothing the second time" \
  "$(pi_eeprom_prefer_nvme <<< "$eeprom")" \
  "$(pi_eeprom_prefer_nvme <<< "$eeprom" | pi_eeprom_prefer_nvme)"
assert_eq "eeprom_set adds missing keys under [all]" \
  $'[pi4]\nA=1\n[all]\nB=2' "$(pi_eeprom_set B 2 <<< $'[pi4]\nA=1')"
assert_eq "eeprom_set does not match key prefixes" \
  $'[all]\nBOOT_ORDER_X=1\nBOOT_ORDER=2' "$(pi_eeprom_set BOOT_ORDER 2 <<< $'[all]\nBOOT_ORDER_X=1')"

# --- Partition IDs ---

fstab=$'PARTUUID=aaaa-01  /boot/firmware  vfat\nPARTUUID=aaaa-02  /  ext4'
assert_eq "partition IDs are replaced in fstab" \
  $'PARTUUID=bbbb-01  /boot/firmware  vfat\nPARTUUID=bbbb-02  /  ext4' \
  "$(pi_replace_partuuids aaaa-01 bbbb-01 aaaa-02 bbbb-02 <<< "$fstab")"

# The scripts below need GNU tools and bash 4+, so they only run on Linux.
if [[ "$(uname -s)" != "Linux" ]]; then
  printf '  [SKIP] setup script tests need Linux\n'
  test_summary
  exit $?
fi

DEBIAN_SHARE="$REPO_DIR/os/debian/.local/share/dotfiles"

# --- NVMe clone checks, with fake disks ---

nvme_clone_check() {
  # Update and verify a fake clone whose fstab holds the given root ID.
  local fstab_root="$1"
  bash -c '
    source "$1/pi/setup-nvme.sh"
    WORK_DIR="$2/work" MOUNT_DIR="$2/clone" DRY_RUN=false
    rm -rf "$2"; mkdir -p "$WORK_DIR" "$MOUNT_DIR"/{etc,usr/sbin,boot/firmware}
    findmnt() { if [[ "${*: -1}" == / ]]; then echo /dev/old2; else echo /dev/old1; fi; }
    as_root() {
      case "$*" in
        *old1) echo aaaa-01 ;; *old2) echo aaaa-02 ;;
        blkid*p1) echo bbbb-01 ;; blkid*p2) echo bbbb-02 ;;
        e2fsck*) ;; *) "$@" ;;
      esac
    }
    run_cmd_as_root() { if [[ "$1" == cp ]]; then "$@"; fi; }
    printf "PARTUUID=aaaa-01  /boot/firmware  vfat\nPARTUUID=%s  /  ext4\n" "$3" > "$MOUNT_DIR/etc/fstab"
    echo "console=tty1 root=PARTUUID=aaaa-02 rootwait" > "$MOUNT_DIR/boot/firmware/cmdline.txt"
    for f in usr/sbin/init boot/firmware/config.txt boot/firmware/kernel_2712.img; do echo x > "$MOUNT_DIR/$f"; done
    update_partition_ids /dev/fake
    verify_clone /dev/fake
  ' _ "$DEBIAN_SHARE" "$WORK/nvme" "$fstab_root"
}
assert_success "a clone pointing at its own partitions passes" nvme_clone_check aaaa-02
assert_eq "cmdline.txt points at the clone" "console=tty1 root=PARTUUID=bbbb-02 rootwait" \
  "$(cat "$WORK/nvme/clone/boot/firmware/cmdline.txt")"
assert_failure "a clone whose fstab points elsewhere is rejected" nvme_clone_check cccc-02

if command -v /usr/sbin/sfdisk >/dev/null 2>&1; then
  truncate -s 20G "$WORK/disk.img"
  bash -c 'source "$1/pi/setup-nvme.sh"; partition_layout' _ "$DEBIAN_SHARE" \
    | /usr/sbin/sfdisk -q "$WORK/disk.img" >/dev/null
  assert_eq "root partition follows boot and fills the disk" "8192 1048576 1056768 40886272" \
    "$(/usr/sbin/sfdisk -d "$WORK/disk.img" | sed -nE 's/.*start= *([0-9]+), size= *([0-9]+).*/\1 \2/p' | paste -sd ' ' -)"
fi

confirm_erase_with() {
  # Even with --force, only the exact device name may pass.
  bash -c 'source "$1/pi/setup-nvme.sh"; DRY_RUN=false FORCE=true; lsblk() { :; }
    confirm_erase /dev/nvme0n1 <<< "$2"' _ "$DEBIAN_SHARE" "$1"
}
assert_success "erase accepts the device name" confirm_erase_with nvme0n1
assert_failure "erase rejects y, even with --force" confirm_erase_with y
assert_failure "erase rejects empty input, even with --force" confirm_erase_with ""

# --- Tailscale firewall ---

firewall() {
  # firewall <interfaces> <macs>
  FIREWALL_LAN_INTERFACES="$1" FIREWALL_RECOVERY_MACS="$2" \
    bash -c 'source "$1/tailscale/setup-tailscale.sh"; render_firewall' _ "$DEBIAN_SHARE" 2>/dev/null
}
rules="$(firewall "wlan0 eth0" "00:11:22:33:44:55 66:77:88:99:aa:bb")"
assert_success "firewall allows each recovery device" \
  grep -qF 'iifname { "wlan0", "eth0" } ether saddr { 00:11:22:33:44:55, 66:77:88:99:aa:bb } tcp dport 22 accept' <<< "$rules"
assert_failure "firewall has no leftover placeholders" grep -q '@@' <<< "$rules"
assert_success "firewall blocks by default" grep -q 'hook input priority filter; policy drop;' <<< "$rules"
assert_failure "firewall without recovery devices allows none" \
  grep -q 'ether saddr' <<< "$(firewall "wlan0" "")"
assert_failure "firewall rejects an invalid MAC" firewall "wlan0" "00:11:22:33:44:55; accept"
assert_failure "firewall rejects an empty interface list" firewall "" ""

mac_check() { bash -c 'source "$1/tailscale/setup-tailscale.sh"; shift; "$@"' _ "$DEBIAN_SHARE" "$@"; }
assert_success "private MAC addresses are recognized" mac_check is_random_mac "9e:00:00:00:00:01"
assert_failure "hardware MAC addresses are not flagged" mac_check is_random_mac "2c:cf:67:00:00:01"

printf '\t\tether saddr 9e:00:00:00:00:01 tcp dport 22 accept\n\t\tether saddr 9e:00:00:00:00:01 udp dport 5353 accept\n' > "$WORK/nft"
assert_eq "existing recovery devices are carried over once" "9e:00:00:00:00:01" \
  "$(mac_check existing_recovery_macs "$WORK/nft")"

test_summary
