# [dotfiles.clxrity.xyz](https://dotfiles.clxrity.xyz)

<img src="https://img.shields.io/github/actions/workflow/status/clxrityy/dotfiles/ci.yml?branch=main&style=plastic&label=CI" alt="CI Status" />

A comprehensive repository containing all files and configurations to restore and reproduce my OS & development environment(s).

- [Operating systems](#operating-systems)
- [Scripts & Utilities](#scripts--utilities)
- [Installation](#installation)

<details>
  <summary><b>What are <i>dotfiles</i>?</b></summary>
  <br>

  > User-specific application configuration is traditionally stored in so called [dotfiles](https://en.wikipedia.org/wiki/dotfile) (files whose filename starts with a dot). It is common practice to track dotfiles with a [version control system](https://wiki.archlinux.org/title/Version_control_system) such as [Git](https://wiki.archlinux.org/title/Git) to keep track of changes and synchronize dotfiles across various hosts.
  >
> ###### *Reference:* [Arch Linux | Dotfiles](https://wiki.archlinux.org/title/Dotfiles)

</details>

---

## Operating systems

Each OS folder under `os/` contains specific configurations, scripts, and installation instructions.

> Note: shared shell configs and repo-wide config live outside OS folders:
>
> - `shell/` (e.g. `.bash_profile`)
> - `common/` (e.g. `.editorconfig`)

- [macOS](./os/macos/README.md)
- [Windows](./os/windows/README.md)
- [Raspberry Pi](./os/debian/README.md#raspberry-pi-boot-from-an-nvme-ssd)

<table>
  <tr style="text-align:center;">
    <th>
      <a href="./os/macos/README.md">
        <img src="https://img.shields.io/badge/macOS-os?style=for-the-badge&logo=apple&logoColor=%23000000&color=%23ffffff" alt="macOS">
      </a>
    </th>
    <th>
      <a href="./os/windows/README.md">
        <img alt="Static Badge" src="https://img.shields.io/badge/windows-windows?style=for-the-badge&logo=gitforwindows&logoColor=%2380B3FF&logoSize=auto&color=white" alt="Windows">
      </a>
    </th>
    <th>
      <a href="./os/debian/README.md#raspberry-pi-boot-from-an-nvme-ssd">
        <img src="https://img.shields.io/badge/Raspberry_Pi-os?style=for-the-badge&logo=raspberrypi&logoColor=%23C51A4A&color=%23ffffff" alt="Raspberry Pi">
      </a>
    </th>
  </tr>
  <tr>
    <td>
      <img src="./.github/img/macos.gif" alt="macOS Example" width="200"/>
    </td>
    <td>
      <img src="./.github/img/windows.png" alt="Windows Example" width="200"/>
    </td>
    <td>
      <img src="./.github/img/pi.png" alt="Raspberry Pi Example" width="200"/>
    </td>
  </tr>
</table>

- [Fedora](./os/fedora/README.md)
- [Rocky Linux](./os/rocky/README.md)
- [Debian](./os/debian/README.md)
  
<table>
  <tr>
    <th>
      <a href="./os/fedora/README.md">
        <img src="https://img.shields.io/badge/fedora-os?style=for-the-badge&logo=fedora&logoColor=%2351A2DA&color=%23ffffff" alt="Fedora">
      </a>
    </th>
    <th>
      <a href="./os/rocky/README.md">
        <img src="https://img.shields.io/badge/Rocky_Linux-os?style=for-the-badge&logo=rockylinux&logoColor=%2310B981&color=%23ffffff" alt="Rocky Linux">
      </a>
    </th>
    <th style="text-align:center;">
      <a href="./os/debian/README.md">
        <img src="https://img.shields.io/badge/Debian-os?style=for-the-badge&logo=debian&logoColor=%23A81D33&color=%23ffffff" alt="Debian">
      </a>
    </th>
  </tr>
  <tr>
    <td>
      <img src="./.github/img/fedora.png" alt="Fedora Example" width="200"/></td>
    <td>
      <img src="./.github/img/rocky.png" alt="Rocky Linux Example" width="200"/></td>
    <td>
      <img src="./.github/img/debian.png" alt="Debian Example" width="200"/>
    </td>
  </tr>
</table>

## Scripts & Utilities

- [scripts/README.md](./scripts/README.md)

View all scripts/utilities and how to use them by running:

```bash
make help
```

> [!NOTE]
> 
> When using `make` to execute script-wrapper targets, pass arguments like:
>
> ```bash
> make <target> ARGS="<args to pass to script>"
> ```
>
> *OR:*
>
> ```bash
> make <target> -- <args to pass to script>
> ```

## Installation


The bootstrap downloads **only** your OS's files, verifies them against `SHA256SUMS`, extracts them to `~/.dotfiles`, and runs `install.sh`.

```bash
# Auto-detect OS 
curl -fsSL https://dotfiles.clxrity.xyz/install.sh | bash

# Pin an OS and pass installer flags
curl -fsSL https://dotfiles.clxrity.xyz/macos.sh | bash -s -- --dry-run --verbose

# Raspberry Pi OS (uses the Debian bundle)
curl -fsSL https://dotfiles.clxrity.xyz/pi.sh | bash

# Download/extract only, run the installer later
curl -fsSL https://dotfiles.clxrity.xyz/install.sh | bash -s -- --no-install

# Read it first
curl -fsSL https://dotfiles.clxrity.xyz/install.sh | less
```

Windows 11 (elevated PowerShell):

```powershell
irm https://dotfiles.clxrity.xyz/install.ps1 | iex
# with flags:
& ([scriptblock]::Create((irm https://dotfiles.clxrity.xyz/install.ps1))) -DryRun
```

> [!NOTE]
>
> - Bootstrap options: `--os <key>`, `--dir <path>` (default `~/.dotfiles`), `--no-install`. Everything else goes to `install.sh`.
> - Re-running updates the bundle in place and keeps `~/.dotfiles/private/`. It refuses to touch a directory that is a git clone or isn't a bundle.
> - Build the site locally with `make pages` (output in `dist/`).

---

## TO-DO

- [x] CI
- [x] Windows
- [x] Debian
- [x] Rocky Linux
- [x] Fedora
- [x] macOS
- [x] Raspberry Pi
- [ ] Ventoy USB setup
- [x] Package migration script
- [x] Quick install via GitHub Pages
- [ ] Development-specific environments
- [ ] VPN configurations
- [ ] SSH config management
- [ ] Container setups (Docker)
