# `~/.dotfiles/os/windows`

Windows 11 setup. Not managed by GNU Stow: `install.ps1` creates symlinks itself.

## Usage

Fresh machine (elevated PowerShell, after downloading [`bootstrap.ps1`](../../bootstrap.ps1)):

```powershell
powershell -ExecutionPolicy Bypass -File .\bootstrap.ps1 [-DryRun] [-Force]
```

Existing clone (Git Bash):

```bash
./install.sh [--dry-run] [--force] [--verbose]
```

`install.sh` detects Windows (`OSTYPE=msys|cygwin|win32`) and runs [`install.ps1`](./install.ps1) through Windows PowerShell. Direct use: `install.ps1 [-DryRun] [-Force] [-VerboseLog] [-SkipDebloat] [-SkipSettings]`.

Warnings are repeated in a summary at the end of the run.

## Layout

- [`choco-packages.txt`](./choco-packages.txt) - Chocolatey packages, one `<id> [command]` per line. A package is skipped if choco already has it or `[command]` is already on PATH. Includes Git, gh, pwsh 7, Windows Terminal, starship, Hack Nerd Font, VS Code, and Unix CLI tools (make, jq, ripgrep, fd, fzf, bat, eza, zoxide, wget, zip, bottom).
- [`modules/settings.ps1`](./modules/settings.ps1) - Explorer, taskbar, dark mode, telemetry/ads, Bing search, long paths, Developer Mode, Windows `sudo` (24H2+), Windows Terminal as the default console
- [`modules/links.ps1`](./modules/links.ps1) - Symlinks for the pwsh profile, `.bash_profile`, `.bashrc`, `.inputrc`, starship and VS Code. Windows Terminal settings and `.minttyrc` are rendered with the detected font and copied, not linked. Also sets git config.
- [`modules/debloat.ps1`](./modules/debloat.ps1) - Removes a fixed Appx list, OneDrive (unless Known Folder Move is active), Copilot and Cortana; sets Edge policies
- [`config/`](./config) - Files that get linked or rendered (Windows Terminal and mintty share the custom "Midnight Vibrant" dark scheme)

## Git Bash as a Unix shell

- `~/.bash_profile` only sources `~/.bashrc`, as on Unix; put local overrides in `~/.bashrc.local`.
- `ln -s` creates real symlinks (`MSYS=winsymlinks:nativestrict`, using Developer Mode); git uses `core.symlinks=true`.
- Aliases: `ls`/`ll`/`la`/`tree` (eza), `open`, `pbcopy`/`pbpaste`, `top`/`htop` (bottom), `update`/`install`/`remove` (choco through `sudo`), `fetch`, `reload`, `mkcd`.
- fzf (Ctrl-R, Ctrl-T, Alt-C), zoxide (`z`), gh completion and starship load when installed. Up/Down search history by prefix (`.inputrc`).

## Font and terminal style

- The installer picks the first installed family of `Hack Nerd Font Mono`, `Hack Nerd Font`, or `Hack NF` (the v2 name) and writes it into the Windows Terminal settings and `~/.minttyrc`. If none is installed it falls back to Cascadia Mono, with a warning.
- VS Code uses a CSS fallback list of the same names, so its settings stay a plain symlink.

## Notes

- Git Bash (installed with Git) is the default profile in Windows Terminal and VS Code; PowerShell 7 stays available as a profile.
- Upgrade git from PowerShell, not Git Bash: git's setup can't replace files that the running `bash.exe` has in use.
- Debloat writes every removal to `%LOCALAPPDATA%\dotfiles\debloat-<timestamp>.log`.
- Edge shows "managed by your organization" once the Edge policies are set.
- Git identity is not set; run `make setup-git-access` from Git Bash.
