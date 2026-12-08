#!/usr/bin/env bash
# shellcheck disable=SC2329

# Mock ffprobe
ffprobe() {
  # echo "MOCK FFPROBE: $*" >&2
  echo "$FFPROBE_OUTPUT"
}

setup() {
  source "scripts/lib/media_filters.sh"
  export FFPROBE_OUTPUT=""
  export PREFER_SDH=0
  export MARK_NORMAL_SUB_DEFAULT=0
  export KEEP_BITMAP_SUBS=0
}

test_plan_mixed_sources() {
  # Setup Mock Data
  # Internal: 0|subrip|eng|English|0|0|0
  # External: /path/to/ext.srt|ita|1|0|0|srt
  
  # Override probe_internal_subs to return fixed string (easiest way to mock)
  probe_internal_subs() {
    echo "0|subrip|eng|English|0|0|0"
  }
  
  discover_external_subs() {
    echo "/path/to/ext.srt|ita|1|0|0|srt"
  }
  
  local plan
  plan="$(build_subtitle_plan "dummy.mkv")"
  
  # Expected Plan:
  # Internal Eng Normal -> Keep (int|0|eng|0|subrip|0)
  # External Ita Forced -> Keep (ext|/path/to/ext.srt|ita|1|srt|0)
  
  assert_contains "$plan" "int|0|eng|0|subrip|0"
  assert_contains "$plan" "ext|/path/to/ext.srt|ita|1|srt|0"
}

test_plan_default_marking() {
  export MARK_NORMAL_SUB_DEFAULT=1
  
  probe_internal_subs() {
    echo "0|subrip|eng|English|0|0|0"
  }
  
  discover_external_subs() {
    echo ""
  }
  
  local plan
  plan="$(build_subtitle_plan "dummy.mkv")"
  
  # Expect is_default=1 (last column)
  assert_contains "$plan" "int|0|eng|0|subrip|1"
}

test_plan_scoring_preference() {
  # 1. External Eng Normal (text)
  # 2. Internal Eng Normal (pgs/bitmap)
  # External text should win over Internal bitmap for the "Normal English" slot.
  
  probe_internal_subs() {
    echo "0|hdmv_pgs_subtitle|eng|English PGS|0|0|0"
  }
  
  discover_external_subs() {
    echo "/ext/eng.srt|eng|0|0|0|srt"
  }
  
  local plan
  plan="$(build_subtitle_plan "dummy.mkv")"
  
  # External should be chosen for Eng Normal slot
  # Internal PGS should be dropped (because we only keep 1 normal eng)
  
  assert_contains "$plan" "ext|/ext/eng.srt|eng|0|srt|0"
  assert_not_contains "$plan" "int|0|eng|0|hdmv_pgs_subtitle|0"
}

test_plan_scoring_external_bitmap_vs_internal_text() {
  export KEEP_BITMAP_SUBS=1

  probe_internal_subs() {
    echo "0|subrip|eng|English|0|0|0"
  }

  discover_external_subs() {
    echo "/ext/eng.sup|eng|0|0|0|sup"
  }

  local plan
  plan="$(build_subtitle_plan "dummy.mkv")"

  # Internal text should win over external bitmap
  assert_contains "$plan" "int|0|eng|0|subrip|0"
  assert_not_contains "$plan" "ext|/ext/eng.sup|eng|0|sup|0"
}

test_plan_prefers_default_normal_track() {
  local input
  input="$(cat tests/fixtures/eng_default_vs_nondefault.txt)"

  probe_internal_subs() {
    echo "$input"
  }

  discover_external_subs() {
    echo ""
  }

  local plan
  plan="$(build_subtitle_plan "dummy.mkv")"

  assert_contains "$plan" "int|1|eng|0|subrip|0"
  assert_not_contains "$plan" "int|0|eng|0|subrip|0"
}

test_plan_prefers_text_over_bitmap_for_same_slot() {
  local input
  input="$(cat tests/fixtures/eng_text_vs_bitmap.txt)"

  probe_internal_subs() {
    echo "$input"
  }

  discover_external_subs() {
    echo ""
  }

  local plan
  plan="$(build_subtitle_plan "dummy.mkv")"

  assert_contains "$plan" "int|1|eng|0|subrip|0"
  assert_not_contains "$plan" "int|0|eng|0|hdmv_pgs_subtitle|0"
}

test_plan_keeps_eng_forced_and_normal_slots() {
  local input
  input="$(cat tests/fixtures/eng_forced_and_normal.txt)"

  probe_internal_subs() {
    echo "$input"
  }

  discover_external_subs() {
    echo ""
  }

  local plan
  plan="$(build_subtitle_plan "dummy.mkv")"

  assert_contains "$plan" "int|0|eng|1|subrip|0"
  assert_contains "$plan" "int|1|eng|0|subrip|0"
}

test_plan_prefers_default_within_forced_slot() {
  local input
  input=$'0|subrip|eng|English forced alt|0|1|0\n1|subrip|eng|English forced default|1|1|0\n2|subrip|eng|English normal|0|0|0'

  probe_internal_subs() {
    echo "$input"
  }

  discover_external_subs() {
    echo ""
  }

  local plan
  plan="$(build_subtitle_plan "dummy.mkv")"

  assert_contains "$plan" "int|1|eng|1|subrip|0"
  assert_not_contains "$plan" "int|0|eng|1|subrip|0"
  assert_contains "$plan" "int|2|eng|0|subrip|0"
}

test_plan_external_bitmap_ignored_when_keep0() {
  export KEEP_BITMAP_SUBS=0

  probe_internal_subs() {
    echo ""
  }

  discover_external_subs() {
    echo "/ext/eng.sup|eng|0|0|0|sup"
  }

  local plan
  plan="$(build_subtitle_plan "dummy.mkv")"

  assert_eq "" "$plan" "Expected empty plan when KEEP_BITMAP_SUBS=0"
}

test_plan_real_ffprobe_fallback_keeps_forced_subtitle() (
  if ! type -P ffmpeg >/dev/null || ! type -P ffprobe >/dev/null; then
    echo "SKIP: real subtitle fallback requires ffmpeg and ffprobe"
    return 0
  fi

  # Use the real ffprobe and the discovery function from the module.
  unset -f ffprobe
  source "scripts/lib/media_filters.sh"

  local tmp fixture raw video_probe plan
  tmp="$(mktemp -d)" || fail "Could not create fixture directory"
  trap 'rm -rf "$tmp"' EXIT
  fixture="$tmp/sample.mkv"
  printf '1\n00:00:00,000 --> 00:00:00,800\nSynthetic subtitle\n' >"$tmp/caption.srt"
  command ffmpeg -nostdin -v error -f lavfi -i 'color=s=32x32:r=1:d=1' \
    -i "$tmp/caption.srt" -map 0:v -map 1:s -map 1:s -map 1:s \
    -c:v mpeg4 -c:s srt \
    -metadata:s:s:0 language=eng -metadata:s:s:0 'title=English, main = primary' \
    -metadata:s:s:1 language=rus -metadata:s:s:2 language=rus \
    -disposition:s:0 default+hearing_impaired -disposition:s:1 forced -disposition:s:2 0 \
    "$fixture" || fail "Could not mux synthetic subtitle fixture"

  local SUB_LANGS=eng,ita
  raw="$(probe_internal_subs "$fixture")"
  assert_eq $'1|subrip|eng|English, main = primary|1|0|1\n2|subrip|rus||0|1|0\n3|subrip|rus||0|0|0' "$raw"

  local expected_plan=$'int|1|eng|0|subrip|0\nint|2|rus|1|subrip|0'
  plan="$(build_subtitle_plan "$fixture")" || fail "Fallback with no batched data failed"
  assert_eq "$expected_plan" "$plan"

  video_probe="$(command ffprobe -v error -select_streams v -show_streams -of flat "$fixture")" ||
    fail "Could not probe synthetic video stream"
  assert_contains "$video_probe" 'codec_type="video"'
  plan="$(build_subtitle_plan "$fixture" "$video_probe")" || fail "Fallback with video-only batched data failed"
  assert_eq "$expected_plan" "$plan"
)

test_plan_title_delimiter_preserves_forced_subtitle() (
  if ! type -P ffmpeg >/dev/null || ! type -P ffprobe >/dev/null; then
    echo "SKIP: subtitle title delimiter test requires ffmpeg and ffprobe"
    return 0
  fi

  unset -f ffprobe
  source "scripts/lib/media_filters.sh"

  local tmp fixture raw batched plan
  tmp="$(mktemp -d)" || fail "Could not create fixture directory"
  trap 'rm -rf "$tmp"' EXIT
  fixture="$tmp/sample.mkv"
  printf '1\n00:00:00,000 --> 00:00:00,800\nSynthetic subtitle\n' >"$tmp/caption.srt"
  command ffmpeg -nostdin -v error -f lavfi -i 'color=s=32x32:r=1:d=1' \
    -i "$tmp/caption.srt" -map 0:v -map 1:s -c:v mpeg4 -c:s srt \
    -metadata:s:s:0 language=rus -metadata:s:s:0 'title=Russian | 100% nouns' \
    -disposition:s:0 forced "$fixture" || fail "Could not mux synthetic subtitle fixture"

  local SUB_LANGS=eng,ita
  plan="$(build_subtitle_plan "$fixture")" || fail "Fallback subtitle planning failed"
  assert_eq 'int|1|rus|1|subrip|0' "$plan" "Forced Russian subtitle was lost in the fallback plan"

  batched="$(probe_file "$fixture")" || fail "Could not probe synthetic fixture"
  plan="$(build_subtitle_plan "$fixture" "$batched")" || fail "Batched subtitle planning failed"
  assert_eq 'int|1|rus|1|subrip|0' "$plan" "Forced Russian subtitle was lost in the batched plan"
  raw="$(probe_internal_subs "$fixture")"
  assert_eq '1|subrip|rus|Russian %7C 100%25 nouns|0|1|0' "$raw"
)

test_cli_subtitle_tie_break_is_stable() (
  if ! type -P ffmpeg >/dev/null || ! type -P ffprobe >/dev/null; then
    echo "SKIP: subtitle tie-break test requires ffmpeg and ffprobe"
    return 0
  fi

  local tmp fixture before after run output mapping subtitle
  tmp="$(mktemp -d)" || fail "Could not create fixture directory"
  trap 'rm -rf "$tmp"' EXIT
  mkdir "$tmp/input" || fail "Could not create input directory"
  fixture="$tmp/input/sample.mkv"
  printf '1\n00:00:00,000 --> 00:00:00,800\nFirst embedded subtitle\n' >"$tmp/first.srt"
  printf '1\n00:00:00,000 --> 00:00:00,800\nSecond embedded subtitle\n' >"$tmp/second.srt"
  printf '1\n00:00:00,000 --> 00:00:00,800\nItalian subtitle\n' >"$tmp/italian.srt"
  printf '1\n00:00:00,000 --> 00:00:00,800\nSidecar subtitle\n' >"$tmp/input/sample.eng.srt"
  command ffmpeg -nostdin -v error -f lavfi -i 'color=s=32x32:r=1:d=1' \
    -i "$tmp/first.srt" -i "$tmp/second.srt" -i "$tmp/italian.srt" \
    -map 0:v -map 1:s -map 2:s -map 3:s -c:v mpeg4 -c:s srt \
    -metadata:s:s:0 language=eng -metadata:s:s:0 'title=Embedded first' \
    -metadata:s:s:1 language=eng -metadata:s:s:1 'title=Embedded second' \
    -metadata:s:s:2 language=ita -metadata:s:s:2 'title=Italian normal' \
    -disposition:s:0 0 -disposition:s:1 0 -disposition:s:2 0 \
    "$fixture" || fail "Could not mux synthetic subtitle fixture"
  before="$(cksum "$fixture" "$tmp/input/sample.eng.srt")" || fail "Could not checksum inputs"

  # With no external preference, the English sidecar and embedded tracks tie.
  # The first embedded stream should win; Italian should be mapped after English.
  for run in 1 2; do
    if ! env LC_ALL=C SUB_LANGS=eng,ita PREFER_EXTERNAL_SUBS=0 PREFER_SDH=0 \
      MARK_NORMAL_SUB_DEFAULT=0 DELETE=0 DELETE_SIDECARS=0 HW_ACCEL=none PARALLEL=1 \
      PROFILE=jellyfin-1080p OUTROOT="$tmp/out-$run" LOG_DIR="$tmp/log-$run" \
      ./run.sh --no-dry-run "$tmp/input" >"$tmp/cli-$run.log" 2>&1; then
      cat "$tmp/cli-$run.log"
      fail "CLI conversion $run failed"
    fi
    output="$tmp/out-$run/sample.mkv"
    [[ -s "$output" ]] || { cat "$tmp/cli-$run.log"; fail "Missing CLI output $run"; }
    mapping="$(command ffprobe -v error -select_streams s \
      -show_entries stream=index,codec_name:stream_tags=language -of flat "$output")" ||
      fail "Could not probe CLI output $run"
    assert_eq $'streams.stream.0.index=1\nstreams.stream.0.codec_name="subrip"\nstreams.stream.0.tags.language="eng"\nstreams.stream.1.index=2\nstreams.stream.1.codec_name="subrip"\nstreams.stream.1.tags.language="ita"' \
      "$mapping" "Unexpected subtitle selection or order in CLI output $run: $mapping"
    subtitle="$(command ffmpeg -nostdin -v error -i "$output" -map 0:s:0 -f srt -)" ||
      fail "Could not read the selected English subtitle in output $run"
    assert_contains "$subtitle" "First embedded subtitle" "Incorrect English subtitle won in output $run"
  done

  after="$(cksum "$fixture" "$tmp/input/sample.eng.srt")" || fail "Could not recheck inputs"
  assert_eq "$before" "$after" "CLI conversion changed an input"
)

test_cli_preserves_forced_sidecar_outside_wanted_languages() (
  if ! type -P ffmpeg >/dev/null || ! type -P ffprobe >/dev/null; then
    echo "SKIP: mixed-language subtitle test requires ffmpeg and ffprobe"
    return 0
  fi

  local tmp fixture sidecar output before after mapping forced_subtitle
  tmp="$(mktemp -d)" || fail "Could not create fixture directory"
  trap 'rm -rf "$tmp"' EXIT
  mkdir "$tmp/input" || fail "Could not create input directory"
  fixture="$tmp/input/mixed.mkv"
  sidecar="$tmp/input/mixed.rus.forced.srt"
  printf '1\n00:00:00,000 --> 00:00:00,800\nEmbedded normal subtitle\n' >"$tmp/normal.srt"
  printf '1\n00:00:00,000 --> 00:00:00,800\nForced Russian sidecar\n' >"$sidecar"
  command ffmpeg -nostdin -v error -f lavfi -i 'color=s=32x32:r=1:d=1' \
    -i "$tmp/normal.srt" -map 0:v -map 1:s -map 1:s -map 1:s -c:v mpeg4 -c:s srt \
    -metadata:s:s:0 language=eng -metadata:s:s:1 language=ita -metadata:s:s:2 language=rus \
    -disposition:s:0 0 -disposition:s:1 0 -disposition:s:2 0 \
    "$fixture" || fail "Could not mux mixed-language fixture"
  before="$(cksum "$fixture" "$sidecar")" || fail "Could not checksum inputs"

  if ! env LC_ALL=C SUB_LANGS=eng,ita PREFER_SDH=0 MARK_NORMAL_SUB_DEFAULT=0 \
    DELETE=0 DELETE_SIDECARS=0 HW_ACCEL=none PARALLEL=1 PROFILE=jellyfin-1080p \
    OUTROOT="$tmp/out" LOG_DIR="$tmp/logs" ./run.sh --no-dry-run "$tmp/input" >"$tmp/cli.log" 2>&1; then
    cat "$tmp/cli.log"
    fail "Mixed-language CLI conversion failed"
  fi
  output="$tmp/out/mixed.mkv"
  [[ -s "$output" ]] || { cat "$tmp/cli.log"; fail "Missing mixed-language CLI output"; }
  mapping="$(command ffprobe -v error -select_streams s \
    -show_entries stream_tags=language:stream_disposition=forced -of csv=p=0 "$output")" ||
    fail "Could not probe mixed-language CLI output"
  assert_eq $'0,eng\n0,ita\n1,rus' "$mapping" "Unexpected subtitle languages or forced flags: $mapping"

  forced_subtitle="$(command ffmpeg -nostdin -v error -i "$output" -map 0:s:2 -f srt -)" ||
    fail "Could not decode the forced Russian subtitle"
  assert_contains "$forced_subtitle" "Forced Russian sidecar" "Wrong Russian subtitle retained"
  after="$(cksum "$fixture" "$sidecar")" || fail "Could not recheck inputs"
  assert_eq "$before" "$after" "Mixed-language conversion changed an input"
)

write_synthetic_pgs() {
  # One 2x2 white cue on a 32x32 canvas, then clear it at 800 ms.
  # Each SUP packet starts with PG, 90 kHz PTS/DTS, type and payload length.
  # Segment order: composition, window, palette, object, end, clear, end.
  # Packet layout: https://ffmpeg.org/doxygen/trunk/supdec_8c_source.html
  printf '%b' '\x50\x47\x00\x00\x00\x00\x00\x00\x00\x00\x16\x00\x13\x00\x20\x00\x20\x10\x00\x00\x80\x00\x00\x01\x00\x00\x00\x00\x00\x01\x00\x01'>"$1" || return 1
  printf '%b' '\x50\x47\x00\x00\x00\x00\x00\x00\x00\x00\x17\x00\x0a\x01\x00\x00\x00\x00\x00\x00\x20\x00\x20'>>"$1" || return 1
  printf '%b' '\x50\x47\x00\x00\x00\x00\x00\x00\x00\x00\x14\x00\x0c\x00\x00\x00\x10\x80\x80\x00\x01\xeb\x80\x80\xff'>>"$1" || return 1
  printf '%b' '\x50\x47\x00\x00\x00\x00\x00\x00\x00\x00\x15\x00\x13\x00\x00\x00\xc0\x00\x00\x0c\x00\x02\x00\x02\x01\x01\x00\x00\x01\x01\x00\x00'>>"$1" || return 1
  printf '%b' '\x50\x47\x00\x00\x00\x00\x00\x00\x00\x00\x80\x00\x00'>>"$1" || return 1
  printf '%b' '\x50\x47\x00\x01\x19\x40\x00\x00\x00\x00\x16\x00\x0b\x00\x20\x00\x20\x10\x00\x01\x00\x00\x00\x00'>>"$1" || return 1
  printf '%b' '\x50\x47\x00\x01\x19\x40\x00\x00\x00\x00\x80\x00\x00'>>"$1" || return 1
}

test_cli_requires_bitmap_opt_in_and_prefers_text() (
  if ! type -P ffmpeg >/dev/null || ! type -P ffprobe >/dev/null; then
    echo "SKIP: bitmap subtitle test requires ffmpeg and ffprobe"
    return 0
  fi

  local tmp fixture sidecar output mode keep expected actual text video_crc sidecar_crc
  tmp="$(mktemp -d)" || fail "Could not create fixture directory"
  trap 'rm -rf "$tmp"' EXIT
  mkdir "$tmp/input" || fail "Could not create input directory"
  fixture="$tmp/input/bitmap.mkv"
  sidecar="$tmp/input/bitmap.eng.srt"
  write_synthetic_pgs "$tmp/cue.sup" || fail "Could not write synthetic PGS cue"
  command ffmpeg -nostdin -v error -f lavfi -i 'color=s=32x32:r=1:d=1' \
    -f sup -i "$tmp/cue.sup" -map 0:v -map 1:s -c:v mpeg4 -c:s copy \
    -metadata:s:s:0 language=eng -disposition:s:0 0 "$fixture" ||
    fail "Could not mux synthetic bitmap fixture"
  video_crc="$(cksum "$fixture")" || fail "Could not checksum the video input"

  for mode in disabled enabled competing; do
    case "$mode" in
      disabled) keep=0; expected='' ;;
      enabled) keep=1; expected='hdmv_pgs_subtitle,eng' ;;
      competing)
        keep=1; expected='subrip,eng'
        printf '1\n00:00:00,000 --> 00:00:00,800\nEnglish text sidecar\n' >"$sidecar"
        sidecar_crc="$(cksum "$sidecar")" || fail "Could not checksum the sidecar input"
        ;;
    esac
    if ! env LC_ALL=C SUB_LANGS=eng,ita KEEP_BITMAP_SUBS="$keep" PREFER_EXTERNAL_SUBS=0 \
      PREFER_SDH=0 MARK_NORMAL_SUB_DEFAULT=0 DELETE=0 DELETE_SIDECARS=0 HW_ACCEL=none \
      PARALLEL=1 PROFILE=jellyfin-1080p OUTROOT="$tmp/out-$mode" LOG_DIR="$tmp/log-$mode" \
      ./run.sh --no-dry-run "$tmp/input" >"$tmp/cli-$mode.log" 2>&1; then
      cat "$tmp/cli-$mode.log"
      fail "Bitmap CLI conversion failed in mode $mode"
    fi
    output="$tmp/out-$mode/bitmap.mkv"
    [[ -s "$output" ]] || { cat "$tmp/cli-$mode.log"; fail "Missing bitmap CLI output in $mode"; }
    actual="$(command ffprobe -v error -select_streams s \
      -show_entries stream=codec_name:stream_tags=language -of csv=p=0 "$output")" ||
      fail "Could not probe subtitle output in $mode"
    assert_eq "$expected" "$actual" "Unexpected subtitle policy output in $mode: $actual"
  done

  text="$(command ffmpeg -nostdin -v error -i "$output" -map 0:s:0 -f srt -)" ||
    fail "Could not decode the selected text subtitle"
  assert_contains "$text" "English text sidecar" "Text sidecar did not win over the bitmap"
  assert_eq "$video_crc" "$(cksum "$fixture")" "Conversion changed the video input"
  assert_eq "$sidecar_crc" "$(cksum "$sidecar")" "Conversion changed the sidecar input"
)

test_cli_prefers_requested_sdh_and_retains_commentary() (
  if ! type -P ffmpeg >/dev/null || ! type -P ffprobe >/dev/null; then
    echo "SKIP: commentary/SDH test requires ffmpeg and ffprobe"
    return 0
  fi

  local tmp fixture before preference expected output tracks commentary primary
  tmp="$(mktemp -d)" || fail "Could not create fixture directory"
  trap 'rm -rf "$tmp"' EXIT
  mkdir "$tmp/input" || fail "Could not create input directory"
  fixture="$tmp/input/commentary.mkv"
  printf '1\n00:00:00,000 --> 00:00:00,800\nStandard English cue\n' >"$tmp/standard.srt"
  printf '1\n00:00:00,000 --> 00:00:00,800\nSDH English cue\n' >"$tmp/sdh.srt"
  printf '1\n00:00:00,000 --> 00:00:00,800\nRussian commentary cue\n' >"$tmp/commentary.srt"
  command ffmpeg -nostdin -v error -f lavfi -i 'color=s=32x32:r=1:d=1' \
    -i "$tmp/standard.srt" -i "$tmp/sdh.srt" -i "$tmp/commentary.srt" \
    -map 0:v -map 1:s -map 2:s -map 3:s -c:v mpeg4 -c:s srt \
    -metadata:s:s:0 language=eng -metadata:s:s:1 language=eng \
    -metadata:s:s:2 language=rus -metadata:s:s:2 'title=Director commentary' \
    -disposition:s:0 0 -disposition:s:1 hearing_impaired -disposition:s:2 0 \
    "$fixture" || fail "Could not mux commentary/SDH fixture"
  before="$(cksum "$fixture")" || fail "Could not checksum the input"

  for preference in 0 1; do
    expected="Standard English cue"
    [[ "$preference" == 0 ]] || expected="SDH English cue"
    if ! env LC_ALL=C SUB_LANGS=eng,ita PREFER_SDH="$preference" MARK_NORMAL_SUB_DEFAULT=1 \
      DELETE=0 DELETE_SIDECARS=0 HW_ACCEL=none PARALLEL=1 PROFILE=jellyfin-1080p \
      OUTROOT="$tmp/out-$preference" LOG_DIR="$tmp/log-$preference" \
      ./run.sh --no-dry-run "$tmp/input" >"$tmp/cli-$preference.log" 2>&1; then
      cat "$tmp/cli-$preference.log"
      fail "Commentary/SDH CLI conversion failed with PREFER_SDH=$preference"
    fi
    output="$tmp/out-$preference/commentary.mkv"
    [[ -s "$output" ]] || { cat "$tmp/cli-$preference.log"; fail "Missing commentary/SDH output"; }
    tracks="$(command ffprobe -v error -select_streams s \
      -show_entries stream_tags=language:stream_disposition=default -of csv=p=0 "$output")" ||
      fail "Could not probe commentary/SDH output"
    assert_eq $'0,rus\n1,eng' "$tracks" "Unexpected languages or default flags: $tracks"
    commentary="$(command ffmpeg -nostdin -v error -i "$output" -map 0:s:0 -f srt -)" ||
      fail "Could not decode the commentary subtitle"
    primary="$(command ffmpeg -nostdin -v error -i "$output" -map 0:s:1 -f srt -)" ||
      fail "Could not decode the primary subtitle"
    assert_contains "$commentary" "Russian commentary cue" "Commentary was not retained"
    assert_contains "$primary" "$expected" "Unexpected primary subtitle for PREFER_SDH=$preference"
  done

  assert_eq "$before" "$(cksum "$fixture")" "Commentary/SDH conversion changed the input"
)

test_cli_handles_undetermined_subtitles_independent_of_input_order() (
  if ! type -P ffmpeg >/dev/null || ! type -P ffprobe >/dev/null; then
    echo "SKIP: unknown-language subtitle test requires ffmpeg and ffprobe"
    return 0
  fi

  local tmp fixture before order eng normal forced output tracks payload
  tmp="$(mktemp -d)" || fail "Could not create fixture directory"
  trap 'rm -rf "$tmp"' EXIT
  mkdir "$tmp/input" || fail "Could not create input directory"
  fixture="$tmp/input/unknown.mkv"
  printf '1\n00:00:00,000 --> 00:00:00,800\nTagged English cue\n' >"$tmp/eng.srt"
  printf '1\n00:00:00,000 --> 00:00:00,800\nUnknown normal cue\n' >"$tmp/normal.srt"
  printf '1\n00:00:00,000 --> 00:00:00,800\nUnknown forced cue\n' >"$tmp/forced.srt"

  for order in tagged-first unknown-first; do
    local -a maps
    if [[ "$order" == tagged-first ]]; then
      maps=(-map 1:s -map 2:s -map 3:s)
      eng=0; normal=1; forced=2
    else
      maps=(-map 3:s -map 2:s -map 1:s)
      eng=2; normal=1; forced=0
    fi
    command ffmpeg -y -nostdin -v error -f lavfi -i 'color=s=32x32:r=1:d=1' \
      -i "$tmp/eng.srt" -i "$tmp/normal.srt" -i "$tmp/forced.srt" \
      -map 0:v "${maps[@]}" -c:v mpeg4 -c:s srt \
      -metadata:s:s:"$eng" language=eng -metadata:s:s:"$normal" 'title=English (unverified)' \
      -disposition:s:"$eng" 0 -disposition:s:"$normal" 0 -disposition:s:"$forced" forced \
      "$fixture" || fail "Could not mux unknown-language fixture in $order"
    before="$(cksum "$fixture")" || fail "Could not checksum the input"

    if ! env LC_ALL=C SUB_LANGS=eng,ita PREFER_SDH=0 MARK_NORMAL_SUB_DEFAULT=0 \
      DELETE=0 DELETE_SIDECARS=0 HW_ACCEL=none PARALLEL=1 PROFILE=jellyfin-1080p \
      OUTROOT="$tmp/out-$order" LOG_DIR="$tmp/log-$order" \
      ./run.sh --no-dry-run "$tmp/input" >"$tmp/cli-$order.log" 2>&1; then
      cat "$tmp/cli-$order.log"
      fail "Unknown-language CLI conversion failed in $order"
    fi
    output="$tmp/out-$order/unknown.mkv"
    [[ -s "$output" ]] || { cat "$tmp/cli-$order.log"; fail "Missing unknown-language CLI output"; }
    tracks="$(command ffprobe -v error -select_streams s \
      -show_entries stream_tags=language:stream_disposition=forced -of csv=p=0 "$output")" ||
      fail "Could not probe subtitle output in $order"
    # Matroska may omit the language tag or expose its default as 'und'.
    assert_eq $'0,eng\n1' "$(printf '%s\n' "$tracks" | sed 's/,und$//')" \
      "Unexpected language or forced flag in $order: $tracks"
    payload="$(command ffmpeg -nostdin -v error -i "$output" -map 0:s:0 -f srt -)" ||
      fail "Could not decode the selected English cue"
    assert_contains "$payload" "Tagged English cue" "Title alone must not supply a language"
    payload="$(command ffmpeg -nostdin -v error -i "$output" -map 0:s:1 -f srt -)" ||
      fail "Could not decode the selected unknown-language cue"
    assert_contains "$payload" "Unknown forced cue" "Wrong unknown-language subtitle kept"
    assert_eq "$before" "$(cksum "$fixture")" "Conversion changed the input"
  done
)

test_cli_maps_interleaved_audio_and_subtitles() (
  if ! type -P ffmpeg >/dev/null || ! type -P ffprobe >/dev/null; then
    echo "SKIP: audio/subtitle mapping test requires ffmpeg and ffprobe"
    return 0
  fi

  local tmp fixture before output video_codec container duration audio_langs subtitles title cue expected actual n
  local -a input_audio_indices=(1 2 3)
  tmp="$(mktemp -d)" || fail "Could not create fixture directory"
  trap 'rm -rf "$tmp"' EXIT
  mkdir "$tmp/input" || fail "Could not create input directory"
  fixture="$tmp/input/interleaved.mkv"
  printf '1\n00:00:00,000 --> 00:00:00,800\nEnglish mapping cue\n' >"$tmp/eng.srt"
  printf '1\n00:00:00,000 --> 00:00:00,800\nItalian mapping cue\n' >"$tmp/ita.srt"

  # Source audio order: Russian main, Italian main, Russian commentary, English main.
  # Interleaving subtitles makes the audio/subtitle ordinals differ from absolute stream IDs.
  command ffmpeg -nostdin -v error -f lavfi -i 'color=s=32x32:r=1:d=1' \
    -f lavfi -i 'sine=frequency=220:sample_rate=48000:duration=1' \
    -f lavfi -i 'sine=frequency=330:sample_rate=48000:duration=1' \
    -f lavfi -i 'sine=frequency=440:sample_rate=48000:duration=1' \
    -f lavfi -i 'sine=frequency=660:sample_rate=48000:duration=1' \
    -i "$tmp/eng.srt" -i "$tmp/ita.srt" \
    -map 0:v -map 1:a -map 6:s -map 2:a -map 3:a -map 5:s -map 4:a \
    -c:v libx264 -pix_fmt yuv420p -c:a flac -c:s srt \
    -metadata:s:a:0 language=rus -metadata:s:a:0 'title=Russian main' \
    -metadata:s:a:1 language=ita -metadata:s:a:1 'title=Italian main' \
    -metadata:s:a:2 language=rus -metadata:s:a:2 'title=Director commentary' \
    -metadata:s:a:3 language=eng -metadata:s:a:3 'title=English main' \
    -metadata:s:s:0 language=ita -metadata:s:s:1 language=eng \
    "$fixture" || fail "Could not mux interleaved mapping fixture"
  before="$(cksum "$fixture")" || fail "Could not checksum the fixture"

  if ! env LC_ALL=C SUB_LANGS=eng,ita PREFER_SDH=0 MARK_NORMAL_SUB_DEFAULT=0 \
    DELETE=0 DELETE_SIDECARS=0 HW_ACCEL=none PARALLEL=1 PROFILE=jellyfin-1080p \
    FORCE_TRANSCODE=0 OUTROOT="$tmp/out" LOG_DIR="$tmp/logs" \
    ./run.sh --no-dry-run "$tmp/input" >"$tmp/cli.log" 2>&1; then
    cat "$tmp/cli.log"
    fail "Interleaved CLI conversion failed"
  fi
  output="$tmp/out/interleaved.mkv"
  [[ -s "$output" ]] || { cat "$tmp/cli.log"; fail "Missing mapped CLI output"; }
  assert_contains "$(cat "$tmp/cli.log")" "Remux successful" "Expected the stream-copy path"
  video_codec="$(command ffprobe -v error -select_streams v \
    -show_entries stream=codec_name -of csv=p=0 "$output")" || fail "Could not probe video"
  assert_eq "h264" "$video_codec" "Expected one H.264 video stream"
  container="$(command ffprobe -v error -show_entries format=format_name \
    -of default=nw=1:nk=1 "$output")" || fail "Could not probe container"
  assert_contains "$container" "matroska" "Expected a Matroska output"
  duration="$(command ffprobe -v error -show_entries format=duration \
    -of default=nw=1:nk=1 "$output")" || fail "Could not probe duration"
  LC_ALL=C awk -v seconds="$duration" 'BEGIN { exit !(seconds >= 0.95 && seconds <= 1.05) }' ||
    fail "Unexpected mapped output duration: $duration"
  audio_langs="$(command ffprobe -v error -select_streams a \
    -show_entries stream_tags=language -of csv=p=0 "$output")" || fail "Could not probe audio"
  assert_eq $'ita\nrus\neng' "$audio_langs" "Wrong audio order or unexpected main Russian track"
  title="$(command ffprobe -v error -select_streams a:1 \
    -show_entries stream_tags=title -of csv=p=0 "$output")" || fail "Could not probe audio title"
  assert_eq "Director commentary" "$title" "Did not keep the commentary audio"
  subtitles="$(command ffprobe -v error -select_streams s \
    -show_entries stream_tags=language -of csv=p=0 "$output")" || fail "Could not probe subtitles"
  assert_eq $'eng\nita' "$subtitles" "Wrong subtitle order or language"

  for n in 0 1 2; do
    expected="$(command ffmpeg -nostdin -v error -i "$fixture" \
      -map "0:a:${input_audio_indices[$n]}" -c copy -f hash -)" || fail "Could not hash input audio $n"
    actual="$(command ffmpeg -nostdin -v error -i "$output" \
      -map "0:a:$n" -c copy -f hash -)" || fail "Could not hash output audio $n"
    assert_eq "$expected" "$actual" "Output audio $n does not match the selected payload"
  done
  cue="$(command ffmpeg -nostdin -v error -i "$output" -map 0:s:0 -f srt -)" ||
    fail "Could not decode the selected English cue"
  assert_contains "$cue" "English mapping cue" "Wrong English subtitle payload"
  cue="$(command ffmpeg -nostdin -v error -i "$output" -map 0:s:1 -f srt -)" ||
    fail "Could not decode the selected Italian cue"
  assert_contains "$cue" "Italian mapping cue" "Wrong Italian subtitle payload"
  assert_eq "$before" "$(cksum "$fixture")" "Mapping conversion changed the fixture"
)

test_cli_preserves_only_planned_subtitle_dispositions() (
  if ! type -P ffmpeg >/dev/null || ! type -P ffprobe >/dev/null; then
    echo "SKIP: subtitle disposition test requires ffmpeg and ffprobe"
    return 0
  fi

  local tmp fixture before run output tracks cue n codec duration container
  local -a cues=("Forced Russian cue" "Default English cue" "Normal Italian cue")
  local -a output_source_indices=(1 2 0)
  tmp="$(mktemp -d)" || fail "Could not create fixture directory"
  trap 'rm -rf "$tmp"' EXIT
  mkdir "$tmp/input" || fail "Could not create input directory"
  fixture="$tmp/input/dispositions.mkv"
  for n in 0 1 2; do
    printf '1\n00:00:00,000 --> 00:00:00,800\n%s\n' "${cues[$n]}" >"$tmp/$n.srt"
  done

  # The forced track is first and default in the source; the output clears its default.
  command ffmpeg -nostdin -v error -f lavfi -i 'color=s=32x32:r=1:d=1' \
    -f lavfi -i 'sine=frequency=440:sample_rate=48000:duration=1' \
    -i "$tmp/0.srt" -i "$tmp/1.srt" -i "$tmp/2.srt" \
    -map 0:v -map 1:a -map 2:s -map 3:s -map 4:s -c:v libx264 -pix_fmt yuv420p -c:a flac -c:s srt \
    -metadata:s:s:0 language=rus -metadata:s:s:1 language=eng -metadata:s:s:2 language=ita \
    -disposition:s:0 default+forced -disposition:s:1 0 -disposition:s:2 0 \
    "$fixture" || fail "Could not mux disposition fixture"
  before="$(cksum "$fixture")" || fail "Could not checksum the disposition fixture"

  for run in 1 2; do
    if ! env LC_ALL=C SUB_LANGS=eng,ita PREFER_SDH=0 MARK_NORMAL_SUB_DEFAULT=1 \
      DELETE=0 DELETE_SIDECARS=0 HW_ACCEL=none PARALLEL=1 PROFILE=jellyfin-1080p \
      FORCE_TRANSCODE=0 OUTROOT="$tmp/out-$run" LOG_DIR="$tmp/log-$run" \
      ./run.sh --no-dry-run "$tmp/input" >"$tmp/cli-$run.log" 2>&1; then
      cat "$tmp/cli-$run.log"
      fail "Disposition CLI conversion failed on run $run"
    fi
    output="$tmp/out-$run/dispositions.mkv"
    [[ -s "$output" ]] || { cat "$tmp/cli-$run.log"; fail "Missing disposition output"; }
    assert_contains "$(cat "$tmp/cli-$run.log")" "Remux successful" "Expected the stream-copy path"
    codec="$(command ffprobe -v error -select_streams v \
      -show_entries stream=codec_name -of csv=p=0 "$output")" || fail "Could not probe video"
    assert_eq "h264" "$codec" "Expected one H.264 video stream"
    container="$(command ffprobe -v error -show_entries format=format_name \
      -of default=nw=1:nk=1 "$output")" || fail "Could not probe container"
    assert_contains "$container" "matroska" "Expected a Matroska output"
    duration="$(command ffprobe -v error -show_entries format=duration \
      -of default=nw=1:nk=1 "$output")" || fail "Could not probe duration"
    LC_ALL=C awk -v seconds="$duration" 'BEGIN { exit !(seconds >= 0.95 && seconds <= 1.05) }' ||
      fail "Unexpected disposition output duration: $duration"
    tracks="$(command ffprobe -v error -select_streams s \
      -show_entries stream=codec_name:stream_disposition=default,forced:stream_tags=language \
      -of csv=p=0 "$output")" || fail "Could not probe subtitle dispositions"
    assert_eq $'subrip,1,0,eng\nsubrip,0,0,ita\nsubrip,0,1,rus' "$tracks" \
      "Unexpected subtitle order, language or default/forced flags on run $run: $tracks"
    for n in 0 1 2; do
      cue="$(command ffmpeg -nostdin -v error -i "$output" -map "0:s:$n" -f srt -)" ||
        fail "Could not decode subtitle $n on run $run"
      assert_contains "$cue" "${cues[${output_source_indices[$n]}]}" "Wrong payload for subtitle $n on run $run"
    done
    assert_eq "$before" "$(cksum "$fixture")" "Disposition conversion changed the fixture"
  done
)

test_cli_dry_run_does_not_create_output_or_logs() (
  if ! type -P ffmpeg >/dev/null || ! type -P ffprobe >/dev/null; then
    echo "SKIP: dry-run filesystem test requires ffmpeg and ffprobe"
    return 0
  fi

  local tmp fixture before report
  tmp="$(mktemp -d)" || fail "Could not create fixture directory"
  trap 'rm -rf "$tmp"' EXIT
  mkdir -p "$tmp/input/with spaces" || fail "Could not create input directory"
  fixture="$tmp/input/with spaces/movie.mkv"
  command ffmpeg -nostdin -v error -f lavfi -i 'color=s=32x32:r=1:d=1' \
    -c:v mpeg4 "$fixture" || fail "Could not create preview fixture"
  before="$(cksum "$fixture")" || fail "Could not checksum the fixture"

  if ! report="$(env LC_ALL=C SCAN_DIR= HW_ACCEL=none PARALLEL=1 DELETE=1 DELETE_SIDECARS=1 \
    SKIP_DELETE_CONFIRM=1 DRY_RUN=0 OUTROOT="$tmp/output with spaces" LOG_DIR="$tmp/logs" \
    ./run.sh --preflight=strict --dry-run "$tmp/input" 2>&1)"; then
    fail "Dry-run preview failed: $report"
  fi
  assert_contains "$report" "[DRY RUN] Would process: $fixture" "Did not preview the generated file"
  [[ ! -e "$tmp/output with spaces" ]] || fail "Dry run created the configured output directory"
  [[ ! -e "$tmp/logs" ]] || fail "Dry run created the configured log directory"
  assert_eq "$before" "$(cksum "$fixture")" "Dry run modified the source"

  # Preview must still consult existing state without acquiring a write lock.
  mkdir "$tmp/logs" "$tmp/logs/.processed.lock" || fail "Could not set up prior processed state"
  printf '%s\n' "$fixture" >"$tmp/logs/.processed"
  before="$(cksum "$tmp/logs/.processed")" || fail "Could not checksum the existing state"
  if ! report="$(env LC_ALL=C SCAN_DIR= HW_ACCEL=none PARALLEL=1 DELETE=0 DELETE_SIDECARS=0 \
    OUTROOT="$tmp/output with spaces" LOG_DIR="$tmp/logs" \
    ./run.sh --dry-run "$tmp/input" 2>&1)"; then
    fail "Dry-run preview with existing state failed: $report"
  fi
  assert_contains "$report" "Skip (already processed): $fixture" "Did not read the existing processed state"
  [[ ! -e "$tmp/logs/conversion.log" && -d "$tmp/logs/.processed.lock" ]] ||
    fail "Preview created a log or modified the prior lock"
  [[ ! -e "$tmp/output with spaces" ]] || fail "Preview created output for a processed file"
  assert_eq "$before" "$(cksum "$tmp/logs/.processed")" "Preview modified prior processed state"
)

test_cached_probe_chooses_real_video_after_attached_art() (
  source "scripts/lib/ffprobe.sh"
  local artwork video
  artwork='streams.stream.0.codec_type="video"
streams.stream.0.disposition.attached_pic=1'
  video='streams.stream.2.codec_type="video"
streams.stream.2.disposition.attached_pic=0'
  assert_eq "" "$(probe_get_primary_video_index "$artwork")" "Attached art is not video"
  assert_eq "2" "$(probe_get_primary_video_index "$artwork"$'\n'"$video")" "Select real video"
)
