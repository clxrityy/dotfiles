#!/usr/bin/env bash
# scripts/dev/build-pages.sh
#
# Purpose:
#   Build the GitHub Pages site that serves clone-free, per-OS dotfiles bundles.
#
# Output (default: ./dist):
#   install.sh            Bootstrap with OS auto-detection
#   <os>.sh               Bootstrap with the OS pinned (macos, fedora, rocky, debian)
#   pi.sh                 Raspberry Pi OS bootstrap (uses the Debian bundle)
#   <os>.tar.gz           Minimal bundle for that OS (root installer + shared libs + packages)
#   install.ps1           Windows bootstrap
#   windows.zip           Windows bundle
#   SHA256SUMS            Checksums verified by the bootstrap scripts
#   index.html            Landing page listing the commands (from scripts/web/index.html)
#
# Usage:
#   ./scripts/dev/build-pages.sh [--out <dir>] [--base-url <url>]
#
# Example (local test):
#   ./scripts/dev/build-pages.sh --base-url http://localhost:8000
#   (cd dist && python3 -m http.server 8000)
#   curl -fsSL localhost:8000/install.sh | bash -s -- --dir /tmp/df-test --dry-run
#
# Notes:
#   - Only git-tracked files are bundled, so private/ and ignored secrets never ship.

set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
OUT_DIR="$REPO_DIR/dist"
BASE_URL="https://dotfiles.clxrity.xyz"

UNIX_OSES=(macos fedora rocky debian)

# Shared by every Unix bundle: root installer, its libs, and the stow packages
# that packages.conf applies to all systems.
UNIX_COMMON_PATHS=(
  install.sh
  packages.conf
  .stowrc
  .stow-local-ignore
  scripts/source.sh
  scripts/lib
  common
  shell
  git
  os/.stow-local-ignore
)

# os/windows/install.ps1 resolves Root as ..\.. and links from common/ and git/.
WINDOWS_PATHS=(common git os/windows)

usage() {
  sed -n '2,/^$/p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --out)      OUT_DIR="$2"; shift 2 ;;
    --base-url) BASE_URL="${2%/}"; shift 2 ;;
    -h|--help)  usage; exit 0 ;;
    *) printf 'Unknown argument: %s\n' "$1" >&2; usage; exit 1 ;;
  esac
done

for tool in git tar zip; do
  command -v "$tool" >/dev/null 2>&1 || { printf 'Missing required tool: %s\n' "$tool" >&2; exit 1; }
done

sha256_line() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1"
  else
    shasum -a 256 "$1"
  fi
}

COMMIT="$(git -C "$REPO_DIR" rev-parse --short HEAD 2>/dev/null || echo unknown)"
if [[ -n "$(git -C "$REPO_DIR" status --porcelain 2>/dev/null)" ]]; then
  COMMIT="$COMMIT-dirty"
fi
BUILD_DATE="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/dotfiles-pages.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

# Avoid macOS AppleDouble (._*) entries in tarballs.
export COPYFILE_DISABLE=1

# stage_bundle <stage_dir> <label> <paths...>
# Copies the tracked files under <paths> into <stage_dir>/dotfiles.
stage_bundle() {
  local stage="$1/dotfiles" label="$2"
  shift 2
  mkdir -p "$stage"

  local file count=0
  while IFS= read -r -d '' file; do
    [[ -f "$REPO_DIR/$file" ]] || continue   # tracked but deleted in worktree
    mkdir -p "$stage/$(dirname "$file")"
    cp -p "$REPO_DIR/$file" "$stage/$file"
    count=$((count + 1))
  done < <(git -C "$REPO_DIR" ls-files -z -- "$@")

  printf '%s %s\nbuilt %s\n' "$label" "$COMMIT" "$BUILD_DATE" > "$stage/.bundle-version"
  printf '  %-8s %3d files\n' "$label" "$count"
}

stamp_bootstrap() {
  # stamp_bootstrap <os-or-empty> <dest>
  sed -e "s|^DEFAULT_BASE_URL=.*|DEFAULT_BASE_URL=\"$BASE_URL\"|" \
      -e "s|^DEFAULT_OS=.*|DEFAULT_OS=\"$1\"|" \
      "$REPO_DIR/scripts/web/bootstrap.sh" > "$2"
  chmod 644 "$2"
}

rm -rf "$OUT_DIR"
mkdir -p "$OUT_DIR"
# Absolute, so steps that cd elsewhere (zip) still write to the right place.
OUT_DIR="$(cd "$OUT_DIR" && pwd)"

printf 'Building bundles (%s) -> %s\n' "$COMMIT" "$OUT_DIR"

for os in "${UNIX_OSES[@]}"; do
  stage_bundle "$WORK/$os" "$os" "${UNIX_COMMON_PATHS[@]}" "os/$os"
  tar -czf "$OUT_DIR/$os.tar.gz" -C "$WORK/$os" dotfiles
  stamp_bootstrap "$os" "$OUT_DIR/$os.sh"
done

# Raspberry Pi OS is Debian, and the Debian installer detects a Pi by itself.
stamp_bootstrap debian "$OUT_DIR/pi.sh"

stage_bundle "$WORK/windows" "windows" "${WINDOWS_PATHS[@]}"
(cd "$WORK/windows" && zip -qrX "$OUT_DIR/windows.zip" dotfiles)

stamp_bootstrap "" "$OUT_DIR/install.sh"
sed -e "s|'https://dotfiles.clxrity.xyz'|'$BASE_URL'|" \
    "$REPO_DIR/scripts/web/bootstrap.ps1" > "$OUT_DIR/install.ps1"

(
  cd "$OUT_DIR"
  for f in install.sh install.ps1 ./*.sh ./*.tar.gz windows.zip; do
    sha256_line "${f#./}"
  done | sort -u -k2 > SHA256SUMS
)

touch "$OUT_DIR/.nojekyll"

# Landing page: static template with build-time placeholders.
sed -e "s|@@BASE_URL@@|$BASE_URL|g" \
    -e "s|@@COMMIT@@|$COMMIT|g" \
    -e "s|@@BUILD_DATE@@|$BUILD_DATE|g" \
    "$REPO_DIR/scripts/web/index.html" > "$OUT_DIR/index.html"

printf 'Done. %s files in %s\n' "$(find "$OUT_DIR" -type f | wc -l | tr -d ' ')" "$OUT_DIR"
