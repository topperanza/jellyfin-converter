#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd -- "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT_PATH="$ROOT/scripts/jellyfin_converter.sh"
VERSION_STRING="$(cat "$ROOT/VERSION")"

TMP_ROOT="$(mktemp -d)"
WORKDIR="$TMP_ROOT/workdir"
STUB_BIN="$TMP_ROOT/bin"

cleanup() {
  rm -rf "$TMP_ROOT"
}
trap cleanup EXIT

mkdir -p "$WORKDIR" "$STUB_BIN"

cat >"$STUB_BIN/ffmpeg" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF

cat >"$STUB_BIN/ffprobe" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF

chmod +x "$STUB_BIN/ffmpeg" "$STUB_BIN/ffprobe"

PATH="$STUB_BIN:$PATH" SCAN_DIR= OUTROOT=converted LOG_DIR="$TMP_ROOT/logs" \
  DRY_RUN=1 DELETE=0 DELETE_SIDECARS=0 PARALLEL=1 HW_ACCEL=none \
  "$SCRIPT_PATH" "$WORKDIR" >"$TMP_ROOT/run-output.txt"

test ! -e "$WORKDIR/converted"
test ! -e "$TMP_ROOT/logs"
grep -q "Jellyfin Video → MKV Converter (v$VERSION_STRING)" "$TMP_ROOT/run-output.txt"

# A real run, even on an empty folder, still initializes the configured paths.
PATH="$STUB_BIN:$PATH" SCAN_DIR= OUTROOT=converted LOG_DIR="$TMP_ROOT/logs" \
  DRY_RUN=0 DELETE=0 DELETE_SIDECARS=0 PARALLEL=1 HW_ACCEL=none \
  "$SCRIPT_PATH" "$WORKDIR" >"$TMP_ROOT/real-output.txt"

test -d "$WORKDIR/converted"
test -f "$TMP_ROOT/logs/conversion.log"
test -f "$TMP_ROOT/logs/.processed"
test -f "$ROOT/examples/env.dry-run.example"
test -f "$ROOT/examples/env.hw-accel.example"
test -f "$ROOT/release/README.md"
grep -q "DRY_RUN=1 DELETE=0" "$ROOT/release/README.md"
grep -q "DRY_RUN=1" "$ROOT/examples/env.dry-run.example"
grep -q "DELETE=0" "$ROOT/examples/env.dry-run.example"
grep -q "DRY_RUN=1" "$ROOT/examples/env.hw-accel.example"
grep -q "DELETE=0" "$ROOT/examples/env.hw-accel.example"
