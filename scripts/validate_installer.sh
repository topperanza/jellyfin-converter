#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd -- "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST_DIR="${1:-$ROOT/dist}"
INSTALL_ROOT="$(mktemp -d)"
HOME_DIR="$INSTALL_ROOT/home"
mkdir -p "$HOME_DIR"

cleanup() {
  rm -rf "$INSTALL_ROOT"
}
trap cleanup EXIT

export HOME="$HOME_DIR"
"$ROOT/install.sh" --version "v$(cat "$ROOT/VERSION")" --artifact-dir "$DIST_DIR" --bin-dir "$INSTALL_ROOT/bin" --install-base "$INSTALL_ROOT/lib"

"$INSTALL_ROOT/bin/jellyfin-converter" --version
"$INSTALL_ROOT/bin/jellyfin-converter" --help >/dev/null
"$INSTALL_ROOT/bin/jellyfin-converter" --self-check >/dev/null

# Exercise the packaged preview through the installed launcher from outside
# the checkout. Python is required for this developer check, not for the CLI.
(
  cd "$INSTALL_ROOT"
  "$INSTALL_ROOT/bin/jellyfin-converter" --preview-gui --help >"$INSTALL_ROOT/preview-help.txt"
  grep -F 'preview-only desktop front end' "$INSTALL_ROOT/preview-help.txt"
  if "$INSTALL_ROOT/bin/jellyfin-converter" --preview-gui --delete \
      >"$INSTALL_ROOT/preview-error.txt" 2>&1; then
    echo "ERROR: Preview launcher accepted a conversion option" >&2
    exit 1
  fi
  grep -F 'unrecognized arguments: --delete' "$INSTALL_ROOT/preview-error.txt"
)

echo "Installer validation passed"
