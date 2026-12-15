#!/usr/bin/env bash
#
# install.sh - Dotfiles Installation Orchestrator
# Detects OS and delegates to environment-specific installers
# =====================================================

set -euo pipefail

# =====================================================
# Script directory resolution
# =====================================================
REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# =====================================================
# Shared libraries
# =====================================================
# Purpose:
#   Keep install scripts DRY by sourcing shared helpers for:
#   - colors/logging
#   - flag parsing
#   - dry-run command execution
#   - OS detection
#   - stow orchestration

LIB_DIR="$REPO_DIR/scripts/lib"
# shellcheck source=/dev/null
source "$REPO_DIR/scripts/source.sh" # This sources all the specific libs for executable scripts (colors, log, banner, prompt) and initializes colors.
# shellcheck source=/dev/null
source "$LIB_DIR/args.sh"
# shellcheck source=/dev/null
source "$LIB_DIR/run.sh"
# shellcheck source=/dev/null
source "$LIB_DIR/os.sh"
# shellcheck source=/dev/null
source "$LIB_DIR/packages.sh"
load_packages_conf
# shellcheck source=/dev/null
source "$LIB_DIR/stow.sh"

init_colors

usage() {
  cat << EOF
${BOLD}Usage:${RESET}
  ${GREEN}./install.sh${RESET} ${BLUE}[options]${RESET}

${BOLD}Description:${RESET}
  Root dotfiles installer. Detects OS, runs GNU Stow, then delegates to the
  OS-specific installer under ${BLUE}./os/macos${RESET}, ${BLUE}./os/fedora${RESET}, ${BLUE}./os/rocky${RESET}, or ${BLUE}./os/debian${RESET}.
  On Windows (Git Bash) Stow is skipped and ${BLUE}./os/windows/install.ps1${RESET} is run instead.

${BOLD}Options:${RESET}
$(print_common_flags_help)

${BOLD}Notes:${RESET}
  - OS-specific flags are supported and passed through.
  - For OS-specific help:
      ${GREEN}./os/macos/install.sh --help${RESET}
      ${GREEN}./os/fedora/install.sh --help${RESET}
      ${GREEN}./os/rocky/install.sh --help${RESET}
      ${GREEN}./os/debian/install.sh --help${RESET}
EOF
}

# =====================================================
# Main execution
# =====================================================
main() {
    parse_common_flags "$@"

    if [[ "$SHOW_HELP" == "true" ]]; then
        usage
        exit 0
    fi

    local os
    os="$(detect_os_key)"

    print_box_banner "       Dotfiles Installation" "         clxrityy/dotfiles"
    log_info "Detected OS: $os"
    log_debug "Repo: $REPO_DIR"
    log_debug "Flags: force=$FORCE, verbose=$VERBOSE, dry-run=$DRY_RUN"

    local -a os_common_args=()
    if [[ "$FORCE" == "true" ]]; then os_common_args+=("--force"); fi
    if [[ "$VERBOSE" == "true" ]]; then os_common_args+=("--verbose"); fi
    if [[ "$DRY_RUN" == "true" ]]; then os_common_args+=("--dry-run"); fi

    if [[ "$os" == "windows" ]]; then
        # Stow is unreliable on Git Bash; install.ps1 creates its own symlinks.
        log_info "Running Windows-specific installation..."
        local ps_script ps_exe
        ps_script="$(cygpath -w "$REPO_DIR/os/windows/install.ps1")"
        # Windows PowerShell 5.1 is always present and ships the Appx/DISM modules debloat needs.
        ps_exe="powershell.exe"

        local -a ps_args=()
        if [[ "$FORCE" == "true" ]]; then ps_args+=("-Force"); fi
        if [[ "$VERBOSE" == "true" ]]; then ps_args+=("-VerboseLog"); fi
        if [[ "$DRY_RUN" == "true" ]]; then ps_args+=("-DryRun"); fi

        "$ps_exe" -NoProfile -ExecutionPolicy Bypass -File "$ps_script" \
          "${ps_args[@]+"${ps_args[@]}"}"
        return
    fi

    if [[ "$os" == "debian" ]]; then
        log_info "Bootstrapping Debian packages required before GNU Stow..."
        bash "$REPO_DIR/os/debian/install.sh" \
          "${os_common_args[@]+"${os_common_args[@]}"}" \
          --bootstrap-packages
    elif [[ "$os" == "fedora" || "$os" == "rocky" ]]; then
      if ! command -v stow >/dev/null 2>&1; then
        log_info "Bootstrapping $os packages required before GNU Stow..."
        bash "$REPO_DIR/os/$os/install.sh" \
          "${os_common_args[@]+"${os_common_args[@]}"}" \
          --bootstrap-packages
      fi
    fi

    # Stow dotfiles first (common to all OS).
    log_info "Symlinking dotfiles using GNU Stow..."
    ensure_stow_installed "$os"
    # backup_conflicting_dotfiles
    stow_packages_for_os "$REPO_DIR" "$os"

    # Delegate to OS-specific installer (pass through any remaining args).
    # Important:
    #   We pass common flags through explicitly so running `install.sh --dry-run`
    #   also runs OS installers in dry-run mode.
    case "$os" in
        macos)
            log_info "Running macOS-specific installation..."
            bash "$REPO_DIR/os/macos/install.sh" \
              "${os_common_args[@]+"${os_common_args[@]}"}" \
              "${REMAINING_ARGS[@]+"${REMAINING_ARGS[@]}"}"
            ;;
        fedora)
            log_info "Running Fedora-specific installation..."
            bash "$REPO_DIR/os/fedora/install.sh" \
              "${os_common_args[@]+"${os_common_args[@]}"}" \
              "${REMAINING_ARGS[@]+"${REMAINING_ARGS[@]}"}"
            ;;
        rocky)
            log_info "Running Rocky Linux-specific installation..."
            bash "$REPO_DIR/os/rocky/install.sh" \
              "${os_common_args[@]+"${os_common_args[@]}"}" \
              "${REMAINING_ARGS[@]+"${REMAINING_ARGS[@]}"}"
            ;;
        debian)
            log_info "Running Debian-specific installation..."
            bash "$REPO_DIR/os/debian/install.sh" \
              "${os_common_args[@]+"${os_common_args[@]}"}" \
              "${REMAINING_ARGS[@]+"${REMAINING_ARGS[@]}"}"
            ;;
        *)
            log_error "Unsupported OS: $os (${OSTYPE:-unknown})"
            log_error "Supported: macOS, Fedora, Rocky Linux, Debian, Windows (Git Bash)"
            exit 1
            ;;
    esac
}

main "$@"
