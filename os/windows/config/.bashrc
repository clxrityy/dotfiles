# shellcheck shell=bash
# os/windows/config/.bashrc -- linked to ~/.bashrc by os/windows/install.ps1.
#
# Purpose:
#   Make Git Bash behave like a Unix shell: real symlinks, sane history, colors,
#   familiar aliases and the same CLI tools as macOS/Linux.
#   Keep this file ASCII with LF line endings (see .gitattributes).

# If not running interactively, don't do anything.
case $- in
  *i*) ;;
  *) return ;;
esac

# =====================================================
# Environment
# =====================================================
# `ln -s` creates real NTFS symlinks (needs Developer Mode, which install.ps1 enables)
# instead of silently copying files.
export MSYS="winsymlinks:nativestrict"
export LANG="en_US.UTF-8"
export EDITOR="nano"
export VISUAL="code --wait"

for dir in "$HOME/.local/bin" "$HOME/bin"; do
  case ":$PATH:" in
    *":$dir:"*) ;;
    *) [[ -d "$dir" ]] && PATH="$dir:$PATH" ;;
  esac
done
unset dir
export PATH

# =====================================================
# History and shell options
# =====================================================
HISTSIZE=10000
HISTFILESIZE=20000
HISTCONTROL=ignoreboth:erasedups
shopt -s histappend checkwinsize cdspell nocaseglob globstar
# Write each command to history right away, so tabs share it.
PROMPT_COMMAND="history -a${PROMPT_COMMAND:+; $PROMPT_COMMAND}"

# =====================================================
# Aliases
# =====================================================
if command -v eza >/dev/null 2>&1; then
  alias ls='eza --group-directories-first --icons=auto'
  alias ll='eza -alF --git --group-directories-first --icons=auto'
  alias la='eza -a --group-directories-first --icons=auto'
  alias l='eza -F --group-directories-first --icons=auto'
  alias tree='eza --tree --icons=auto'
else
  alias ls='ls --color=auto'
  alias ll='ls -alF'
  alias la='ls -A'
  alias l='ls -CF'
fi
alias grep='grep --color=auto'
alias ..='cd ..'
alias ...='cd ../..'
alias reload='exec bash -l'
alias fetch='fastfetch'

if command -v btm >/dev/null 2>&1; then
  alias top='btm'
  alias htop='btm'
fi

# macOS habits.
alias pbcopy='cat > /dev/clipboard'
alias pbpaste='cat /dev/clipboard'

# open [path...]: open files/folders with their default Windows app (Explorer for folders).
open() {
  if (($# == 0)); then
    set -- .
  fi
  local target
  for target in "$@"; do
    start "" "$(cygpath -w "$target")"
  done
}

mkcd() { mkdir -p "$1" && cd "$1" || return; }

# Package management, like the Linux .bashrc files. Windows sudo needs 24H2+.
if command -v sudo >/dev/null 2>&1; then
  alias update='sudo choco upgrade all -y'
  alias install='sudo choco install -y'
  alias remove='sudo choco uninstall -y'
else
  alias update='choco upgrade all -y'
  alias install='choco install -y'
  alias remove='choco uninstall -y'
fi

# =====================================================
# Tool integrations
# =====================================================
if command -v fzf >/dev/null 2>&1; then
  # Ctrl-R history search, Ctrl-T file picker, Alt-C cd.
  eval "$(fzf --bash 2>/dev/null)"
fi

if command -v zoxide >/dev/null 2>&1; then
  eval "$(zoxide init bash)"
fi

if command -v gh >/dev/null 2>&1; then
  eval "$(gh completion -s bash 2>/dev/null)"
fi

# Prompt last, so it wraps the PROMPT_COMMAND set above.
if command -v starship >/dev/null 2>&1; then
  eval "$(starship init bash)"
fi

# Put user overrides in ~/.bashrc.local (not tracked).
if [[ -f "$HOME/.bashrc.local" ]]; then
  # shellcheck source=/dev/null
  source "$HOME/.bashrc.local"
fi
