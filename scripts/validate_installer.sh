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
VERSION="v$(cat "$ROOT/VERSION")"
"$ROOT/install.sh" --version "$VERSION" --artifact-dir "$DIST_DIR" --bin-dir "$INSTALL_ROOT/bin" --install-base "$INSTALL_ROOT/lib"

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

  # Resolve the bridge from the installed tree, but reuse the checkout tests.
  # Keep bytecode out of the verified package and use generated media only.
  PYTHONDONTWRITEBYTECODE=1 PYTHONPATH="$INSTALL_ROOT/lib/$VERSION" \
    python3 -m unittest discover -s "$ROOT/tests" -p test_preview_gui.py -v
)

# Prove the installed operator path, not just commands from the checkout.
# Start with a clean environment so DRY_RUN and deletion use package defaults.
(
  cd "$INSTALL_ROOT"
  scratch="$(pwd -P)"
  mkdir -p "$scratch/input with spaces"
  media="$scratch/input with spaces/test clip.mkv"
  output="$scratch/converted/test clip.mkv"
  ffmpeg -nostdin -v error -f lavfi -i 'color=s=32x32:r=1:d=1' -c:v mpeg4 "$media"
  cp "$media" "$scratch/original.mkv"

  installed_cli() {
    env -i PATH="${TEST_PATH:-$PATH}" HOME="$HOME" LC_ALL=C HW_ACCEL=none \
      OUTROOT="${TEST_OUTROOT:-$scratch/converted}" OVERWRITE="${TEST_OVERWRITE:-0}" \
      LOG_DIR="${TEST_LOG_DIR:-$scratch/conversion-logs}" \
      "$INSTALL_ROOT/bin/jellyfin-converter" "$@"
  }

  installed_cli -- "$scratch/input with spaces" >"$scratch/default-run.txt" 2>&1 ||
    { cat "$scratch/default-run.txt" >&2; exit 1; }
  grep -F "[DRY RUN] Would process: $media" "$scratch/default-run.txt"
  test ! -e "$scratch/converted"
  test ! -e "$scratch/conversion-logs"
  cmp "$scratch/original.mkv" "$media"

  # Use the packaged GUI bridge with the same folder the conversion will use.
  # This is headless: it tests the handoff after a folder has been selected,
  # not the native dialog itself. Conversion remains an explicit CLI action.
  if ! env -i PATH="$PATH" HOME="$HOME" LC_ALL=C HW_ACCEL=none \
    PYTHONDONTWRITEBYTECODE=1 PYTHONPATH="$INSTALL_ROOT/lib/$VERSION" \
    OUTROOT="$scratch/converted" LOG_DIR="$scratch/conversion-logs" \
    python3 - "$scratch/input with spaces" "$INSTALL_ROOT/lib/$VERSION" \
      >"$scratch/gui-bridge-run.txt" 2>&1 <<'PYTHON'
import subprocess
import sys
from pathlib import Path

from scripts import preview_gui

if preview_gui.ROOT != Path(sys.argv[2]).resolve():
    raise SystemExit("Preview bridge did not load from the installed package")
with preview_gui.start_preview(sys.argv[1]) as process:
    try:
        output, _ = process.communicate(timeout=30)
    except subprocess.TimeoutExpired:
        preview_gui.stop_preview(process)
        raise
    print(output, end="")
    if process.returncode:
        raise SystemExit(process.returncode)
PYTHON
  then
    cat "$scratch/gui-bridge-run.txt" >&2
    exit 1
  fi
  grep -F "[DRY RUN] Would process: $media" "$scratch/gui-bridge-run.txt" ||
    { cat "$scratch/gui-bridge-run.txt" >&2; exit 1; }
  test ! -e "$scratch/converted"
  test ! -e "$scratch/conversion-logs"
  cmp "$scratch/original.mkv" "$media"

  native_picker_status=0
  if [[ "${JELLYFIN_NATIVE_PICKER_SMOKE:-0}" == 1 ]]; then
    OUTROOT="$scratch/converted" LOG_DIR="$scratch/conversion-logs" HW_ACCEL=none \
      python3 "$ROOT/tests/native_picker_smoke.py" \
        "$INSTALL_ROOT/bin/jellyfin-converter" "$scratch/input with spaces" ||
      native_picker_status=$?
    if [[ "$native_picker_status" != 0 ]]; then
      echo "Native picker failed; running installed CLI conversion as an independent control" >&2
    fi
    test ! -e "$scratch/converted"
    test ! -e "$scratch/conversion-logs"
    cmp "$scratch/original.mkv" "$media"
  fi

  installed_cli --no-dry-run -- "$scratch/input with spaces" >"$scratch/real-run.txt" 2>&1 ||
    { cat "$scratch/real-run.txt" >&2; exit 1; }
  grep -F 'Mode: dry=0 delete=0' "$scratch/real-run.txt"
  if [[ ! -s "$output" ]]; then
    cat "$scratch/real-run.txt" >&2
    echo "ERROR: Installed CLI did not produce the expected Matroska output" >&2
    exit 1
  fi
  cmp "$scratch/original.mkv" "$media"
  ffprobe -v error -show_entries stream=codec_type,codec_name:format=format_name,duration \
    -of json "$output" >"$scratch/output-probe.json"
  python3 - "$scratch/output-probe.json" <<'PYTHON'
import json
import sys

with open(sys.argv[1], encoding="utf-8") as report:
    probe = json.load(report)
if probe["streams"] != [{"codec_type": "video", "codec_name": "h264"}]:
    raise SystemExit(f"Unexpected installed output streams: {probe['streams']}")
info = probe["format"]
if "matroska" not in info["format_name"].split(",") or not 0.95 <= float(info["duration"]) <= 1.05:
    raise SystemExit(f"Unexpected installed output format or duration: {info}")
print("Installed CLI: one-second H.264 Matroska verified; source unchanged")
PYTHON

  ffmpeg -nostdin -v error -xerror -i "$output" -map 0:v:0 -f null -
  if [[ "$native_picker_status" != 0 ]]; then
    echo "Independent installed CLI control: output decoded; source unchanged"
  else
    echo "Packaged preview bridge to explicit CLI conversion: output decoded; source unchanged"
  fi

  # Verify a fresh process honors the prior successful run, instead of just
  # emitting another valid encode. Freeze mtime to catch in-place rewriting.
  processed="$scratch/conversion-logs/.processed"
  printf '%s\n' "$media" >"$scratch/expected-processed"
  cmp "$scratch/expected-processed" "$processed"
  touch -t 200001010000 "$output"
  output_stamp() {
    python3 -c 'import os, sys; s = os.stat(sys.argv[1]); print(s.st_ino, s.st_size, s.st_mtime_ns)' "$output"
  }
  before="$(output_stamp)"
  cp "$output" "$scratch/first-output.mkv"

  installed_cli --no-dry-run -- "$scratch/input with spaces" >"$scratch/rerun.txt" 2>&1 ||
    { cat "$scratch/rerun.txt" >&2; exit 1; }
  grep -Fx "Skip (already processed): $media" "$scratch/rerun.txt"
  test "$(output_stamp)" = "$before"
  cmp "$scratch/first-output.mkv" "$output"
  cmp "$scratch/expected-processed" "$processed"
  cmp "$scratch/original.mkv" "$media"
  echo "Installed CLI rerun: prior output, processed index and source unchanged"

  # Failed conversion must not mark an input done or leave a misleading output.
  # Use a second generated input and retain the prior successful run's state.
  mkdir "$scratch/retry-input"
  retry="$scratch/retry-input/retry clip.mkv"
  retry_output="$scratch/converted/retry clip.mkv"
  printf '%s\n' 'Not a video: synthetic installer recovery test.' >"$retry"
  cp "$retry" "$scratch/bad-original"
  if installed_cli --no-dry-run -- "$scratch/retry-input" >"$scratch/failed-run.txt" 2>&1; then
    cat "$scratch/failed-run.txt" >&2
    echo "ERROR: Installed CLI reported success for invalid media" >&2
    exit 1
  fi
  grep -F "Source: $retry" "$scratch/failed-run.txt"
  test ! -e "$retry_output"
  cmp "$scratch/bad-original" "$retry"
  cmp "$scratch/expected-processed" "$processed"

  cp "$scratch/original.mkv" "$retry"
  installed_cli --no-dry-run -- "$scratch/retry-input" >"$scratch/retry.txt" 2>&1 ||
    { cat "$scratch/retry.txt" >&2; exit 1; }
  ffprobe -v error -select_streams v:0 -show_entries stream=codec_name -of default=nw=1:nk=1 \
    "$retry_output" | grep -Fx h264
  printf '%s\n' "$retry" >>"$scratch/expected-processed"
  cmp "$scratch/expected-processed" "$processed"
  cmp "$scratch/original.mkv" "$retry"
  test "$(output_stamp)" = "$before"
  cmp "$scratch/first-output.mkv" "$output"
  cmp "$scratch/original.mkv" "$media"
  echo "Installed CLI recovery: failed input was not marked done; repaired input converted on retry"

  # A different media file with the same basename targets the earlier output.
  # Identify the skipped source without changing the existing output or index.
  mkdir "$scratch/collision-input"
  collision="$scratch/collision-input/test clip.mp4"
  ffmpeg -nostdin -v error -f lavfi -i 'color=c=red:s=32x32:r=1:d=1' -c:v mpeg4 "$collision"
  cp "$collision" "$scratch/collision-original.mp4"
  for mode in --dry-run --no-dry-run; do
    installed_cli "$mode" -- "$scratch/collision-input" >"$scratch/collision-$mode.txt" 2>&1 ||
      { cat "$scratch/collision-$mode.txt" >&2; exit 1; }
    grep -Fx "Skip (exists): $scratch/converted/./test clip.mkv (source: $collision)" "$scratch/collision-$mode.txt" ||
      { cat "$scratch/collision-$mode.txt" >&2; exit 1; }
    test "$(output_stamp)" = "$before"
    cmp "$scratch/first-output.mkv" "$output"
    cmp "$scratch/expected-processed" "$processed"
    cmp "$scratch/collision-original.mp4" "$collision"
  done
  echo "Installed CLI collision: skipped source identified; existing output and index unchanged"

  # A Matroska audio file named .mkv should not appear as a video conversion.
  mkdir "$scratch/no-video-input"
  audio="$scratch/no-video-input/audio only.mkv"
  ffmpeg -nostdin -v error -f lavfi -i 'sine=frequency=440:sample_rate=44100:duration=1' \
    -c:a aac "$audio"
  cp "$audio" "$scratch/audio-original.mkv"
  installed_cli -- "$scratch/no-video-input" >"$scratch/audio-preview.txt" 2>&1 ||
    { cat "$scratch/audio-preview.txt" >&2; exit 1; }
  grep -Fx "Skip (no readable video stream): $audio" "$scratch/audio-preview.txt" ||
    { cat "$scratch/audio-preview.txt" >&2; exit 1; }
  if grep -F "[DRY RUN] Would process: $audio" "$scratch/audio-preview.txt"; then
    echo "ERROR: Audio-only input appeared in the video conversion plan" >&2
    exit 1
  fi
  if installed_cli --no-dry-run -- "$scratch/no-video-input" >"$scratch/audio-run.txt" 2>&1; then
    cat "$scratch/audio-run.txt" >&2
    echo "ERROR: Audio-only input was accepted for video conversion" >&2
    exit 1
  fi
  grep -Fx "ERROR: No readable video stream: $audio" "$scratch/audio-run.txt"
  test ! -e "$scratch/converted/audio only.mkv"
  cmp "$scratch/audio-original.mkv" "$audio"
  cmp "$scratch/expected-processed" "$processed"
  echo "Installed CLI: audio-only input skipped in preview and rejected on conversion"

  # Some audio-only MP4 files report cover art as a video stream. Verify the
  # fixture really has artwork and that both modes distinguish it from video.
  art="$scratch/generated-cover.png"
  ffmpeg -nostdin -v error -f lavfi -i 'color=c=red:s=32x32:r=1:d=1' \
    -frames:v 1 -threads:v 1 "$art"
  mkdir "$scratch/cover-only-input" "$scratch/covered-video-input"
  covered_audio="$scratch/cover-only-input/covered audio.mp4"
  ffmpeg -nostdin -v error -i "$audio" -i "$art" -map 0:a:0 -map 1:v:0 \
    -c copy -disposition:v:0 attached_pic "$covered_audio"
  ffprobe -v error -select_streams v:0 -show_entries stream_disposition=attached_pic \
    -of default=nw=1:nk=1 "$covered_audio" | grep -Fx 1
  cp "$covered_audio" "$scratch/covered-audio-original.mp4"
  installed_cli -- "$scratch/cover-only-input" >"$scratch/cover-preview.txt" 2>&1 ||
    { cat "$scratch/cover-preview.txt" >&2; exit 1; }
  grep -Fx "Skip (no readable video stream): $covered_audio" "$scratch/cover-preview.txt" ||
    { cat "$scratch/cover-preview.txt" >&2; exit 1; }
  if grep -F "[DRY RUN] Would process: $covered_audio" "$scratch/cover-preview.txt"; then
    echo "ERROR: Cover art appeared in the video conversion plan" >&2
    exit 1
  fi
  if installed_cli --no-dry-run -- "$scratch/cover-only-input" >"$scratch/cover-run.txt" 2>&1; then
    cat "$scratch/cover-run.txt" >&2
    echo "ERROR: Cover art was accepted as video" >&2
    exit 1
  fi
  grep -Fx "ERROR: No readable video stream: $covered_audio" "$scratch/cover-run.txt"
  test ! -e "$scratch/converted/covered audio.mkv"
  cmp "$scratch/covered-audio-original.mp4" "$covered_audio"
  cmp "$scratch/expected-processed" "$processed"

  covered_video="$scratch/covered-video-input/covered video.mp4"
  ffmpeg -nostdin -v error -f lavfi -i 'color=s=64x48:r=2:d=1' -i "$art" \
    -map 0:v:0 -map 1:v:0 -c:v:0 mpeg4 -c:v:1 copy -disposition:v:1 attached_pic "$covered_video"
  ffprobe -v error -select_streams v -show_entries stream_disposition=attached_pic \
    -of default=nw=1:nk=1 "$covered_video" | grep -Fx 1
  cp "$covered_video" "$scratch/covered-video-original.mp4"
  installed_cli --no-dry-run -- "$scratch/covered-video-input" >"$scratch/covered-video.txt" 2>&1 ||
    { cat "$scratch/covered-video.txt" >&2; exit 1; }
  ffprobe -v error -count_frames -select_streams v \
    -show_entries stream=codec_name,width,height,nb_read_frames -of csv=p=0 \
    "$scratch/converted/covered video.mkv" >"$scratch/covered-video-probe.txt"
  printf '%s\n' 'h264,64,48,2' >"$scratch/expected-covered-video"
  cmp "$scratch/expected-covered-video" "$scratch/covered-video-probe.txt"
  cmp "$scratch/covered-video-original.mp4" "$covered_video"
  printf '%s\n' "$covered_video" >>"$scratch/expected-processed"
  cmp "$scratch/expected-processed" "$processed"
  echo "Installed CLI: attached cover art is not video; real video with artwork converted"

  # Even with overwrite opted in, choosing the input root as the destination
  # must stop before media, log or processed-state writes.
  mkdir "$scratch/in-place-input" "$scratch/hardlink-out"
  in_place="$scratch/in-place-input/protected.mkv"
  cp "$scratch/original.mkv" "$in_place"
  ln -s "$scratch/in-place-input" "$scratch/input-alias"
  for mode in --dry-run --no-dry-run; do
    if TEST_OUTROOT="$scratch/input-alias" TEST_LOG_DIR="$scratch/blocked-logs" \
        TEST_OVERWRITE=1 installed_cli "$mode" -- "$scratch/in-place-input" \
        >"$scratch/in-place-$mode.txt" 2>&1; then
      cat "$scratch/in-place-$mode.txt" >&2
      echo "ERROR: Installed CLI allowed the scan root as output" >&2
      exit 1
    fi
    grep -Fx "ERROR: Output root must not be the scan directory: $scratch/input-alias" \
      "$scratch/in-place-$mode.txt"
    test ! -e "$scratch/blocked-logs"
    cmp "$scratch/original.mkv" "$in_place"
  done

  ln "$in_place" "$scratch/hardlink-out/protected.mkv"
  TEST_OUTROOT="$scratch/hardlink-out" TEST_OVERWRITE=1 installed_cli --no-dry-run \
    -- "$scratch/in-place-input" >"$scratch/hardlink.txt" 2>&1 ||
    { cat "$scratch/hardlink.txt" >&2; exit 1; }
  grep -Fx "Skip (source is same as output): $in_place" "$scratch/hardlink.txt"
  test "$in_place" -ef "$scratch/hardlink-out/protected.mkv"
  cmp "$scratch/original.mkv" "$in_place"
  cmp "$scratch/expected-processed" "$processed"
  echo "Installed CLI: refuses in-place output and preserves same-file aliases"

  # Padded decimal height applies exactly like an unpadded limit, even
  # with an already compatible source that archive policy would remux.
  mkdir "$scratch/policy-input"
  policy_input="$scratch/policy-input/padded height.mkv"
  policy_output="$scratch/converted/padded height.mkv"
  ffmpeg -nostdin -v error -f lavfi -i 'color=s=128x96:r=1:d=1' \
    -f lavfi -i 'sine=440:sample_rate=48000' -t 1 -c:v libx264 -c:a aac \
    -metadata:s:a:0 language=eng "$policy_input"
  cp "$policy_input" "$scratch/policy-original.mkv"
  installed_cli --profile archive --target-height 000 -- "$scratch/policy-input" \
    >"$scratch/policy-zero.txt" 2>&1 ||
    { cat "$scratch/policy-zero.txt" >&2; exit 1; }
  grep -F 'Target height: 0' "$scratch/policy-zero.txt"
  grep -F '(method: remux)' "$scratch/policy-zero.txt"
  test ! -e "$policy_output"
  installed_cli --profile archive --target-height 080 --no-dry-run -- "$scratch/policy-input" \
    >"$scratch/policy-encoded.txt" 2>&1 ||
    { cat "$scratch/policy-encoded.txt" >&2; exit 1; }
  grep -F 'Scaling video to 80p maximum height' "$scratch/policy-encoded.txt"
  ffprobe -v error -select_streams V:0 -show_entries stream=codec_name,height \
    -of csv=p=0 "$policy_output" | grep -Fx 'h264,80'
  cmp "$scratch/policy-original.mkv" "$policy_input"
  printf '%s\n' "$policy_input" >>"$scratch/expected-processed"
  cmp "$scratch/expected-processed" "$processed"
  echo "Installed CLI: padded decimal limits applied; 080 scaled to 80p and 000 remained disabled"

  # A directory named like the expected file must never be shown as
  # convertible or reach the encoder, even with overwrite enabled.
  mkdir "$scratch/blocked-input" "$scratch/converted/blocked clip.mkv" "$scratch/counting-ffmpeg"
  blocked_input="$scratch/blocked-input/blocked clip.mkv"
  blocked_dest="$scratch/converted/blocked clip.mkv"
  cp "$scratch/original.mkv" "$blocked_input"
  printf '%s\n' 'Existing directory contents' >"$blocked_dest/keep"
  cp "$blocked_dest/keep" "$scratch/expected-keep"
  cat >"$scratch/counting-ffmpeg/ffmpeg" <<'STUB'
#!/usr/bin/env bash
touch "${0%/*}/invoked"
exit 1
STUB
  chmod +x "$scratch/counting-ffmpeg/ffmpeg"
  TEST_OVERWRITE=1 TEST_LOG_DIR="$scratch/destination-preview-logs" \
    installed_cli -- "$scratch/blocked-input" >"$scratch/blocked-preview.txt" 2>&1 ||
    { cat "$scratch/blocked-preview.txt" >&2; exit 1; }
  grep -F 'Skip (destination is a directory):' "$scratch/blocked-preview.txt"
  grep -F "(source: $blocked_input)" "$scratch/blocked-preview.txt"
  ! grep -F '[DRY RUN] Would process:' "$scratch/blocked-preview.txt" || exit 1
  test ! -e "$scratch/destination-preview-logs"
  if TEST_OVERWRITE=1 TEST_PATH="$scratch/counting-ffmpeg:$PATH" \
      installed_cli --no-dry-run -- "$scratch/blocked-input" >"$scratch/blocked-convert.txt" 2>&1; then
    cat "$scratch/blocked-convert.txt" >&2
    echo "ERROR: Conversion accepted a directory as its output file" >&2
    exit 1
  fi
  grep -F 'ERROR: Destination is a directory:' "$scratch/blocked-convert.txt"
  test ! -e "$scratch/counting-ffmpeg/invoked"
  cmp "$scratch/original.mkv" "$blocked_input"
  cmp "$scratch/expected-keep" "$blocked_dest/keep"
  test "$(find "$blocked_dest" -mindepth 1 -print)" = "$blocked_dest/keep"
  cmp "$scratch/expected-processed" "$processed"
  test -z "$(find "$scratch/converted" -name '.jellyfin-converter.*' -print)"
  echo "Installed CLI: skips directory destinations in preview and rejects conversion before encoding"

  # Make FFmpeg write a partial file and fail while replacing a valid output.
  # The old output must remain intact until a replacement is verified.
  mkdir "$scratch/overwrite-input" "$scratch/failing-ffmpeg"
  overwrite_input="$scratch/overwrite-input/replace clip.mkv"
  overwrite_output="$scratch/converted/replace clip.mkv"
  cp "$scratch/original.mkv" "$overwrite_input"
  ffmpeg -nostdin -v error -f lavfi -i 'color=c=blue:s=64x48:r=1:d=1' \
    -c:v libx264 "$overwrite_output"
  cp "$overwrite_output" "$scratch/previous-output.mkv"
  cat >"$scratch/failing-ffmpeg/ffmpeg" <<'STUB'
#!/usr/bin/env bash
target="${@: -1}"
printf '%s\n' 'Synthetic partial conversion' >"$target"
exit 1
STUB
  chmod +x "$scratch/failing-ffmpeg/ffmpeg"
  if TEST_PATH="$scratch/failing-ffmpeg:$PATH" TEST_OVERWRITE=1 \
      installed_cli --no-dry-run -- "$scratch/overwrite-input" >"$scratch/overwrite-fail.txt" 2>&1; then
    cat "$scratch/overwrite-fail.txt" >&2
    echo "ERROR: Failed replacement reported success" >&2
    exit 1
  fi
  grep -F 'Transcode failed!' "$scratch/overwrite-fail.txt"
  cmp "$scratch/previous-output.mkv" "$overwrite_output"
  cmp "$scratch/original.mkv" "$overwrite_input"
  cmp "$scratch/expected-processed" "$processed"
  test -z "$(find "$scratch/converted" -name '.jellyfin-converter.*' -print)"

  TEST_OVERWRITE=1 installed_cli --no-dry-run -- "$scratch/overwrite-input" \
    >"$scratch/overwrite-success.txt" 2>&1 ||
    { cat "$scratch/overwrite-success.txt" >&2; exit 1; }
  ffprobe -v error -select_streams V:0 -show_entries stream=codec_name,width,height \
    -of csv=p=0 "$overwrite_output" | grep -Fx 'h264,32,32'
  cmp "$scratch/original.mkv" "$overwrite_input"
  printf '%s\n' "$overwrite_input" >>"$scratch/expected-processed"
  cmp "$scratch/expected-processed" "$processed"
  test -z "$(find "$scratch/converted" -name '.jellyfin-converter.*' -print)"
  echo "Installed CLI: failed overwrite preserved prior output; verified retry replaced it"



  if [[ "$native_picker_status" != 0 ]]; then
    echo "ERROR: Native picker remains unverified; independent CLI checks did not waive it" >&2
    exit "$native_picker_status"
  fi
)

echo "Installer validation passed"
