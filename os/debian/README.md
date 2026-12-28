# `~/.dotfiles/os/debian`

## Files included

- [`install.sh`](./install.sh) - Debian-specific installation entrypoint
  - Installs Debian-only packages and dependencies using `apt`
  - Configures shell tooling, custom MOTD, and GNOME defaults
  - Does not run GNU Stow (symlinking is handled by the root installer)
- [`apt-packages.txt`](./apt-packages.txt) - Base CLI/workstation packages
- [`gnome-packages.txt`](./gnome-packages.txt) - GNOME desktop packages
- [`pi-packages.txt`](./pi-packages.txt) - Extra packages for Raspberry Pi
- [`.zshrc`](./.zshrc) - Lean Zsh configuration with a customizable prompt
- [`.bashrc`](./.bashrc) - Bash fallback configuration for interactive shells
- [`.local/share/dotfiles/debian/apply-gnome-defaults.sh`](./.local/share/dotfiles/debian/apply-gnome-defaults.sh) - Applies GNOME defaults and enables auto-tiling best effort
- [`.local/share/dotfiles/motd/dotfiles-debian-motd`](./.local/share/dotfiles/motd/dotfiles-debian-motd) - Custom MOTD renderer
- [`.local/share/dotfiles/motd/dotfiles-motd.conf.example`](./.local/share/dotfiles/motd/dotfiles-motd.conf.example) - Example personalization file for `/etc/default/dotfiles-motd`
- [`.local/share/dotfiles/motd/art/`](./.local/share/dotfiles/motd/art) - ASCII art for the MOTD
- [`.local/share/dotfiles/pi/setup-nvme.sh`](./.local/share/dotfiles/pi/setup-nvme.sh) - Moves a Raspberry Pi from SD card to NVMe SSD
- [`.local/share/dotfiles/tailscale/`](./.local/share/dotfiles/tailscale) - Tailscale setup and tailnet-only firewall

## Installation

Prefer running the root installer, which:

1. Detects your OS
2. Runs GNU Stow for `common/`, `shell/`, and the OS folder
3. Delegates to the Debian installer

From the repo root:

```bash
bash install.sh
```

To run only the Debian steps (without stow), from the repo root:

```bash
bash os/debian/install.sh
```

## Login message (MOTD)

```bash
make motd                   # install or update
sudo dotfiles-debian-motd   # preview
```

Settings live in `/etc/default/dotfiles-motd`, which is never overwritten. The [example file](./.local/share/dotfiles/motd/dotfiles-motd.conf.example) lists every option, including which sections to show and in what order.

To use your own ASCII art, save it as a text file and point `MOTD_ART_FILE` at it. Color it with tags such as `{green}` and `{red}`; [`raspberry.txt`](./.local/share/dotfiles/motd/art/raspberry.txt) is an example.

Debian's own login text is turned off. To bring it back:

```bash
sudo mv /etc/motd.dotfiles-backup /etc/motd
sudo chmod +x /etc/update-motd.d/10-uname
```

## Raspberry Pi: boot from an NVMe SSD

Clones the running SD card system to the NVMe, then sets the bootloader to try NVMe, USB and SD, in that order.

> [!WARNING]
> This erases the NVMe. You have to type its name to confirm, even with `--force`.

```bash
make pi-nvme ARGS="--status"    # show the current boot setup
make pi-nvme ARGS="--dry-run"   # show what would happen
make pi-nvme
```

Leave the SD card in as a fallback:

- If the NVMe isn't bootable, the Pi starts from the SD card by itself.
- If the NVMe starts but hangs, unplug it and the Pi starts from the SD card.
- The previous bootloader config is saved on the SD card as `/var/backups/rpi-eeprom-<date>.conf`. Restore it with `sudo rpi-eeprom-config --apply <file>`.

If no NVMe is detected, check that `/boot/firmware/config.txt` contains `dtparam=pciex1`.

## Tailscale (optional)

```bash
make tailscale ARGS="setup"              # install, log in, apply preferences
make tailscale ARGS="firewall apply"     # allow only tailnet traffic for 10 minutes
make tailscale ARGS="firewall confirm"   # keep it, including after reboots
```

After `firewall apply`, open a **new** SSH session over Tailscale before confirming. If you get locked out, wait 10 minutes or reboot and the previous rules come back.

Settings live in `/etc/default/dotfiles-tailscale`. `FIREWALL_RECOVERY_MACS` lists devices that can still use SSH over the LAN if Tailscale is down. Turn off the private Wi-Fi address on those devices for your home network, or their address may change.

## Without `make`

The [bootstrap bundle](../../README.md#installation) doesn't include the Makefile. Run the scripts directly from `~/.dotfiles`:

```bash
bash os/debian/install.sh --motd-only
bash os/debian/.local/share/dotfiles/pi/setup-nvme.sh --status
bash os/debian/.local/share/dotfiles/tailscale/setup-tailscale.sh setup
```

## Notes

- `gh` is installed separately from the base apt package list; if your Debian repos do not provide it, the installer adds the official GitHub CLI apt source and retries.
- GNOME auto-tiling is installed on a best-effort basis using distro packages when available.
- Prompt customization belongs in `~/.zshrc.local` to keep the tracked config clean.
- MOTD personalization belongs in `/etc/default/dotfiles-motd`.
- Git identity/auth bootstrap is available via `make setup-git-access`.
