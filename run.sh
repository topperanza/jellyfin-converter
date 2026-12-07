#!/usr/bin/env bash
set -euo pipefail

SCRIPT_PATH="${BASH_SOURCE[0]}"
while [[ -L "$SCRIPT_PATH" ]]; do
  LINK_TARGET="$(readlink "$SCRIPT_PATH")"
  if [[ "$LINK_TARGET" == /* ]]; then
    SCRIPT_PATH="$LINK_TARGET"
  else
    SCRIPT_PATH="$(cd -- "$(dirname "$SCRIPT_PATH")" && pwd)/$LINK_TARGET"
  fi
done

SCRIPT_DIR="$(cd -- "$(dirname "$SCRIPT_PATH")" && pwd)"
# The GUI is opt-in. Regular CLI and installer paths never require Python.
if [[ "${1:-}" == "--preview-gui" ]]; then
  shift
  if ! command -v python3 >/dev/null 2>&1; then
    printf '%s\n' 'Desktop preview requires Python 3 and Tk. The CLI works without them.' >&2
    exit 1
  fi
  exec python3 "$SCRIPT_DIR/scripts/preview_gui.py" "$@"
fi

exec "$SCRIPT_DIR/scripts/jellyfin_converter.sh" "$@"
