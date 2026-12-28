#!/usr/bin/env bash
# scripts/lib/pi.sh
#
# Purpose:
#   Raspberry Pi detection and the text edits needed to move a system between
#   disks (bootloader config, partition IDs).
#
# Notes:
#   - The edit functions read stdin and write stdout. They never touch the
#     system, so they can be tested anywhere.
#
# Reference:
#   - https://www.raspberrypi.com/documentation/computers/raspberry-pi.html#raspberry-pi-bootloader-configuration

# Read right to left: NVMe (6), USB (4), SD card (1), then start over (f).
PI_NVME_BOOT_ORDER="0xf146"

pi_model() {
  local model_file="${1:-/proc/device-tree/model}"
  [[ -r "$model_file" ]] || return 1
  tr -d '\0' < "$model_file"
}

is_raspberry_pi() {
  local model
  model="$(pi_model "$@")" || return 1
  [[ "$model" == *"Raspberry Pi"* ]]
}

pi_supports_nvme_boot() {
  # Usage: pi_supports_nvme_boot "<model string>"
  case "$1" in
    *"Raspberry Pi 5"*|*"Compute Module 4"*|*"Compute Module 5"*) return 0 ;;
    *) return 1 ;;
  esac
}

pi_eeprom_set() {
  # Set KEY=VALUE in a bootloader config, adding it under [all] if missing.
  # Usage: pi_eeprom_set KEY VALUE < old > new
  awk -v key="$1" -v value="$2" '
    /^\[/ { section = $0 }
    index($0, key "=") == 1 { print key "=" value; found = 1; next }
    { print }
    END {
      if (!found) {
        if (section != "" && section != "[all]") print "[all]"
        print key "=" value
      }
    }
  '
}

pi_eeprom_prefer_nvme() {
  # Usage: rpi-eeprom-config | pi_eeprom_prefer_nvme
  # PICE_PROBE is a common typo that the bootloader silently ignores.
  sed '/^PICE_PROBE=/d' \
    | pi_eeprom_set PCIE_PROBE 1 \
    | pi_eeprom_set BOOT_ORDER "$PI_NVME_BOOT_ORDER"
}

pi_replace_partuuids() {
  # Usage: pi_replace_partuuids OLD_BOOT NEW_BOOT OLD_ROOT NEW_ROOT < old > new
  sed -e "s/PARTUUID=$1/PARTUUID=$2/g" -e "s/PARTUUID=$3/PARTUUID=$4/g"
}
