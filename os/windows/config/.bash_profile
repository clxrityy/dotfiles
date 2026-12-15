# shellcheck shell=bash
# os/windows/config/.bash_profile -- linked to ~/.bash_profile by os/windows/install.ps1.
#
# Git Bash starts login shells (Windows Terminal, VS Code, mintty), so keep this a thin
# wrapper and put interactive settings in ~/.bashrc, as on Unix.

if [[ -f "$HOME/.bashrc" ]]; then
  # shellcheck source=/dev/null
  source "$HOME/.bashrc"
fi
