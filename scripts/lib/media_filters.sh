#!/usr/bin/env bash

LIB_DIR="$(cd -- "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/lib/compat.sh
source "$LIB_DIR/compat.sh"
# shellcheck source=scripts/lib/ffprobe.sh
source "$LIB_DIR/ffprobe.sh"

# Language mapping with English/Italian focus
map_lang() {
  local t="$1"
  t="$(to_lower "$t")"
  case "$t" in
    en|eng|english) echo "eng" ;;
    it|ita|italian) echo "ita" ;;
    de|deu|ger|german) echo "deu" ;;
    fr|fra|fre|french) echo "fra" ;;
    es|spa|spanish) echo "spa" ;;
    pt|por|portuguese|br|ptbr|pt-br) echo "por" ;;
    nl|nld|dut|dutch) echo "nld" ;;
    pl|pol|polish) echo "pol" ;;
    tr|tur|turkish) echo "tur" ;;
    ru|rus|russian) echo "rus" ;;
    ar|ara|arabic) echo "ara" ;;
    ja|jpn|jp|japanese) echo "jpn" ;;
    ko|kor|korean) echo "kor" ;;
    zh|zho|chi|chinese|cn) echo "zho" ;;
    *) echo "" ;;
  esac
}

# Normalize language code: empty/missing/und/unknown -> und
normalize_lang() {
  local l="$1"
  if [[ -z "$l" || "$l" == "und" || "$l" == "unknown" ]]; then
    echo "und"
  else
    echo "$l"
  fi
}

is_wanted_lang() {
  local lang="$1"
  local target="${SUB_LANGS:-eng,ita}"
  # Check if lang is in the comma-separated list
  if [[ ",$target," == *",$lang,"* ]]; then
    return 0
  fi
  return 1
}

is_eng_or_ita() {
  # Deprecated: use is_wanted_lang
  is_wanted_lang "$1"
}

is_commentary_title() {
  local title_lower="$1"
  title_lower="$(to_lower "$title_lower")"
  [[ "$title_lower" =~ (commentary|commento|kommentar|comentario) ]]
}

probe_internal_subs() {
  local src="$1"
  local probe_data
  probe_data="$(ffprobe -v error -select_streams s \
    -show_entries stream=index,codec_name,codec_type:stream_tags=language,title:stream_disposition=default,forced,hearing_impaired \
    -of flat "$src" < /dev/null 2>/dev/null)" || return 0
  probe_internal_subs_from_data "$probe_data"
}

probe_internal_subs_from_data() {
  local probe_data="$1"
  local idxs
  idxs=$(probe_get_stream_indices "$probe_data" "subtitle")
  
  # A stream's flat key ordinal can differ from its index after -select_streams.
  if [[ -n "$idxs" ]]; then
    local ordinal
    while read -r ordinal; do
      local idx
      idx=$(probe_get_stream_val "$probe_data" "$ordinal" "index")
      [[ "$idx" =~ ^[0-9]+$ ]] || continue
      local codec
      codec=$(probe_get_stream_val "$probe_data" "$ordinal" "codec_name")
      local lang
      lang=$(probe_get_stream_val "$probe_data" "$ordinal" "tags.language")
      local title
      title=$(probe_get_stream_val "$probe_data" "$ordinal" "tags.title")
      # Keep free-form metadata within its own field in the pipe-delimited record.
      title="${title//%/%25}"
      title="${title//|/%7C}"
      local is_default
      is_default=$(probe_get_stream_val "$probe_data" "$ordinal" "disposition.default")
      local is_forced
      is_forced=$(probe_get_stream_val "$probe_data" "$ordinal" "disposition.forced")
      local is_hi
      is_hi=$(probe_get_stream_val "$probe_data" "$ordinal" "disposition.hearing_impaired")
      
      # Format: index|codec|lang|title|default|forced|hearing_impaired
      echo "${idx}|${codec}|${lang}|${title}|${is_default}|${is_forced}|${is_hi}"
    done <<< "$idxs"
  fi
}

is_text_codec() {
  local c
  c="$(to_lower "$1")"
  case "$c" in
    subrip|ass|ssa|mov_text|webvtt|microdvd|sami|subviewer|realtext) return 0 ;;
    *) return 1 ;;
  esac
}

is_bitmap_codec() {
  local c
  c="$(to_lower "$1")"
  case "$c" in
    hdmv_pgs_subtitle|dvdsub|xsub|dvb_subtitle|pgssub) return 0 ;;
    *) return 1 ;;
  esac
}

is_bitmap_sidecar_ext() {
  local ext
  ext="$(to_lower "$1")"
  case "$ext" in
    sup|idx) return 0 ;;
    *) return 1 ;;
  esac
}

set_named_array() {
  local name="$1"
  shift
  case "$name" in
    audio_map_args) audio_map_args=("$@") ;;
    russian_tracks) russian_tracks=("$@") ;;
    sub_inputs) sub_inputs=("$@") ;;
    sub_langs) sub_langs=("$@") ;;
    sub_forced) sub_forced=("$@") ;;
    sub_files) sub_files=("$@") ;;
    *) echo "ERROR: Unsupported array reference '$name'" >&2; return 1 ;;
  esac
}

append_named_array() {
  local name="$1"
  shift
  case "$name" in
    audio_map_args) audio_map_args+=("$@") ;;
    russian_tracks) russian_tracks+=("$@") ;;
    sub_inputs) sub_inputs+=("$@") ;;
    sub_langs) sub_langs+=("$@") ;;
    sub_forced) sub_forced+=("$@") ;;
    sub_files) sub_files+=("$@") ;;
    *) echo "ERROR: Unsupported array reference '$name'" >&2; return 1 ;;
  esac
}

set_named_scalar() {
  local name="$1"
  local value="$2"
  printf -v "$name" '%s' "$value"
}

increment_named_scalar() {
  local name="$1"
  local current=0
  printf -v current '%s' "${!name:-0}"
  if [[ ! "$current" =~ ^[0-9]+$ ]]; then
    current=0
  fi
  current=$((current + 1))
  printf -v "$name" '%s' "$current"
}

build_audio_map_args() {
  local audio_info="$1"
  local out_map_args="$2"
  local out_russian_tracks="$3"
  local out_has_eng_or_ita="$4"
  local out_has_non_russian="$5"

  set_named_array "$out_map_args"
  set_named_array "$out_russian_tracks"
  set_named_scalar "$out_has_eng_or_ita" "0"
  set_named_scalar "$out_has_non_russian" "0"

  if [[ -n "$audio_info" ]]; then
    while IFS=, read -r idx lang title; do
      [[ -z "$idx" ]] && continue
      local mapped_lang; mapped_lang=$(map_lang "$lang")
      local is_commentary=0
      is_commentary_title "$title" && is_commentary=1

      if [[ "$is_commentary" -eq 1 ]]; then
        append_named_array "$out_map_args" "-map" "0:$idx"
        echo "  → Keeping audio track $idx: commentary ($mapped_lang)"
      elif is_eng_or_ita "$mapped_lang"; then
        append_named_array "$out_map_args" "-map" "0:$idx"
        set_named_scalar "$out_has_eng_or_ita" "1"
        set_named_scalar "$out_has_non_russian" "1"
        echo "  → Keeping audio track $idx: $mapped_lang"
      elif [[ "$mapped_lang" == "rus" ]]; then
        append_named_array "$out_russian_tracks" "$idx"
        echo "  ⚠ Russian track $idx (will skip if other languages available)"
      elif [[ -n "$mapped_lang" ]]; then
        append_named_array "$out_map_args" "-map" "0:$idx"
        set_named_scalar "$out_has_non_russian" "1"
        echo "  → Keeping audio track $idx: $mapped_lang (non-Russian)"
      elif [[ -z "$mapped_lang" || "$lang" == "und" ]]; then
        if [[ "${ALLOW_UND_AUDIO:-0}" -eq 1 ]]; then
          append_named_array "$out_map_args" "-map" "0:$idx"
          set_named_scalar "$out_has_non_russian" "1"
          echo "  → Keeping audio track $idx: unknown (preserving)"
        else
          echo "  × Skipping audio track $idx: unknown (not allowed)"
        fi
      fi
    done <<< "$audio_info" || true
  fi

  return 0
}

finalize_audio_selection() {
  local audio_map_ref="$1"
  local russian_tracks_ref="$2"
  local has_eng_or_ita="$3"
  local has_non_russian="$4"
  local -a rus_tracks=()

  case "$russian_tracks_ref" in
    russian_tracks)
      # shellcheck disable=SC2206
      rus_tracks=(${russian_tracks[@]-})
      ;;
    *) echo "ERROR: Unsupported array reference '$russian_tracks_ref'" >&2; return 1 ;;
  esac

  if [[ "$has_eng_or_ita" -eq 0 && "$has_non_russian" -eq 0 && "${#rus_tracks[@]}" -gt 0 ]]; then
    echo "  → No non-Russian audio found, keeping Russian track(s) as fallback"
    local rus_idx
    for rus_idx in "${rus_tracks[@]}"; do
      append_named_array "$audio_map_ref" "-map" "0:$rus_idx"
      echo "  → Keeping audio track $rus_idx: rus (fallback)"
    done
  elif [[ "${#rus_tracks[@]}" -gt 0 && "$has_non_russian" -eq 1 ]]; then
    local rus_idx
    for rus_idx in "${rus_tracks[@]}"; do
      echo "  × Skipping audio track $rus_idx: rus (other languages available)"
    done
  fi

  case "$audio_map_ref" in
    audio_map_args)
      if [[ "${audio_map_args+x}" != "x" || "${#audio_map_args[@]}" -eq 0 ]]; then
        echo "  → No audio tracks selected, keeping all audio tracks"
        audio_map_args=("-map" "0:a?")
      fi
      ;;
    *)
      echo "ERROR: Unsupported array reference '$audio_map_ref'" >&2
      return 1
      ;;
  esac
}

collect_subtitle() {
  local subfile="$1"
  local base="$2"
  local sub_inputs_ref="$3"
  local sub_langs_ref="$4"
  local sub_forced_ref="$5"
  local sub_files_ref="$6"
  local sub_idx_ref="$7"

  local fname; fname="$(basename "$subfile")"
  local rest="${fname#"${base}"}"
  rest="${rest%.*}"

  local lang="" forced=0
  local rest_lower="$rest"
  rest_lower="$(to_lower "$rest_lower")"
  local is_commentary=0
  is_commentary_title "$rest_lower" && is_commentary=1

  IFS='._- ()[]' read -r -a tokens <<< "$rest"
  local tk
  for tk in "${tokens[@]}"; do
    [[ -z "$tk" ]] && continue
    [[ -z "$lang" ]] && lang="$(map_lang "$tk")"
    [[ "$tk" =~ ^(forced|forzato|forzati|zwangs|obligatoire)$ ]] && forced=1
  done

  local should_add=0
  local target_lang="${lang:-und}"
  if [[ "$is_commentary" -eq 1 ]]; then
    echo "  + sub: $subfile  commentary lang=$target_lang forced=$forced"
    should_add=1
  elif is_eng_or_ita "$lang"; then
    target_lang="$lang"
    echo "  + sub: $subfile  lang=$target_lang forced=$forced"
    should_add=1
  else
    echo "  × skipping sub: $subfile  lang=${lang:-unknown} (not eng/ita/commentary)"
  fi

  if [[ "$should_add" -eq 1 ]]; then
    append_named_array "$sub_inputs_ref" "-i" "$subfile"
    append_named_array "$sub_langs_ref" "$target_lang"
    append_named_array "$sub_forced_ref" "$forced"
    append_named_array "$sub_files_ref" "$subfile"
    increment_named_scalar "$sub_idx_ref"
  fi
}

SUBTITLE_SELECTION_MAP_ARGS=()
SUBTITLE_INTERNAL_COUNT=0

subtitle_policy_rank() {
  local mapped_lang="$1"
  local is_forced="$2"
  local is_default="$3"
  local is_commentary="$4"
  local codec_label="$5"

  local lang_score=2
  [[ "$mapped_lang" == "eng" ]] && lang_score=0
  [[ "$mapped_lang" == "ita" ]] && lang_score=1

  local forced_score=1
  [[ "$is_forced" -eq 1 ]] && forced_score=0

  local default_score=1
  [[ "$is_default" -eq 1 ]] && default_score=0

  local codec_score=1
  if is_text_codec "$codec_label"; then
    codec_score=0
  elif is_bitmap_codec "$codec_label" || is_bitmap_sidecar_ext "$codec_label"; then
    codec_score=1
  fi

  local commentary_score=0
  [[ "$is_commentary" -eq 1 ]] && commentary_score=-1

  echo $(( commentary_score*10000 + lang_score*1000 + forced_score*100 + default_score*10 + codec_score ))
}

select_internal_subtitles() {
  local subtitle_info="$1"

  SUBTITLE_SELECTION_MAP_ARGS=()
  SUBTITLE_INTERNAL_COUNT=0
  SUBTITLE_SELECTED_INDEXES=""

  local ranks_buf=""

  if [[ -n "$subtitle_info" ]]; then
    while IFS= read -r __line__; do
      [[ -z "$__line__" ]] && continue
      local __sep__=","
      [[ "$__line__" == *"|"* ]] && __sep__="|"
      # shellcheck disable=SC2034
      IFS="$__sep__" read -r sub_stream_idx sub_codec sub_lang sub_title sub_default sub_forced sub_hi <<< "$__line__"
      [[ -z "$sub_stream_idx" || ! "$sub_stream_idx" =~ ^[0-9]+$ ]] && continue
      local mapped_lang; mapped_lang="$(map_lang "$sub_lang")"
      [[ -z "$mapped_lang" ]] && mapped_lang="$(normalize_lang "$sub_lang")"
      local is_commentary=0; is_commentary_title "$sub_title" && is_commentary=1
      local is_forced=0; [[ "${sub_forced:-0}" =~ ^[0-9]+$ ]] && [[ "${sub_forced:-0}" -gt 0 ]] && is_forced=1
      local is_default=0; [[ "${sub_default:-0}" =~ ^[0-9]+$ ]] && [[ "${sub_default:-0}" -gt 0 ]] && is_default=1
      local rank
      rank="$(subtitle_policy_rank "$mapped_lang" "$is_forced" "$is_default" "$is_commentary" "$sub_codec")"
      local display_lang="$mapped_lang"; [[ -z "$display_lang" && -n "$sub_lang" ]] && display_lang="$sub_lang"; [[ -z "$display_lang" ]] && display_lang="unknown"
      local codec_label="$sub_codec"; [[ -z "$codec_label" ]] && codec_label="unknown"
      ranks_buf+="${rank}|${sub_stream_idx}|${display_lang}|${codec_label}|${is_forced}|${is_default}|${is_commentary}"$'\n'
    done <<< "$subtitle_info"
  fi

  local ENG_NORMAL=0 ENG_FORCED=0 ITA_NORMAL=0 ITA_FORCED=0
  local chosen=""
  if [[ -n "$ranks_buf" ]]; then
    while IFS='|' read -r rank idx lang codec is_forced is_default is_commentary; do
      [[ -z "$idx" ]] && continue
      if [[ " $chosen " == *" $idx "* ]]; then
        continue
      fi
      local mapped="$lang"
      [[ "$mapped" == "english" || "$mapped" == "en" ]] && mapped="eng"
      [[ "$mapped" == "italian" || "$mapped" == "it" ]] && mapped="ita"

      if [[ "$is_commentary" -eq 1 ]]; then
        SUBTITLE_SELECTION_MAP_ARGS+=("-map" "0:$idx")
        ((SUBTITLE_INTERNAL_COUNT+=1))
        SUBTITLE_SELECTED_INDEXES+=" $idx"
        chosen+=" $idx"
        echo "  → Keeping subtitle track $idx: commentary ($codec)"
        continue
      fi
      if [[ "$mapped" == "eng" ]]; then
        if [[ "$is_forced" -eq 1 && "$ENG_FORCED" -eq 0 ]]; then
          SUBTITLE_SELECTION_MAP_ARGS+=("-map" "0:$idx"); ((SUBTITLE_INTERNAL_COUNT+=1)); SUBTITLE_SELECTED_INDEXES+=" $idx"; chosen+=" $idx"; ENG_FORCED=1
          echo "  → Keeping subtitle track $idx: eng ($codec)"
        elif [[ "$is_forced" -eq 0 && "$ENG_NORMAL" -eq 0 ]]; then
          SUBTITLE_SELECTION_MAP_ARGS+=("-map" "0:$idx"); ((SUBTITLE_INTERNAL_COUNT+=1)); SUBTITLE_SELECTED_INDEXES+=" $idx"; chosen+=" $idx"; ENG_NORMAL=1
          echo "  → Keeping subtitle track $idx: eng ($codec)"
        fi
        continue
      elif [[ "$mapped" == "ita" ]]; then
        if [[ "$is_forced" -eq 1 && "$ITA_FORCED" -eq 0 ]]; then
          SUBTITLE_SELECTION_MAP_ARGS+=("-map" "0:$idx"); ((SUBTITLE_INTERNAL_COUNT+=1)); SUBTITLE_SELECTED_INDEXES+=" $idx"; chosen+=" $idx"; ITA_FORCED=1
          echo "  → Keeping subtitle track $idx: ita ($codec)"
        elif [[ "$is_forced" -eq 0 && "$ITA_NORMAL" -eq 0 ]]; then
          SUBTITLE_SELECTION_MAP_ARGS+=("-map" "0:$idx"); ((SUBTITLE_INTERNAL_COUNT+=1)); SUBTITLE_SELECTED_INDEXES+=" $idx"; chosen+=" $idx"; ITA_NORMAL=1
          echo "  → Keeping subtitle track $idx: ita ($codec)"
        fi
        continue
      else
        if [[ "$is_forced" -eq 1 ]]; then
          SUBTITLE_SELECTION_MAP_ARGS+=("-map" "0:$idx")
          ((SUBTITLE_INTERNAL_COUNT+=1))
          SUBTITLE_SELECTED_INDEXES+=" $idx"
          chosen+=" $idx"
          echo "  → Keeping subtitle track $idx: $lang ($codec) [forced]"
        fi
      fi
    done < <(printf '%s' "$ranks_buf" | sort -t '|' -k1,1n -k2,2n)
  fi

  if [[ "$SUBTITLE_INTERNAL_COUNT" -eq 0 && -n "$ranks_buf" ]]; then
    # Fallback: Pick the highest ranked track (first in sorted list)
    local first_line
    first_line=$(printf '%s' "$ranks_buf" | sort -t '|' -k1,1n -k2,2n | head -n1)
    if [[ -n "$first_line" ]]; then
      # shellcheck disable=SC2034
      IFS='|' read -r rank idx lang codec is_forced is_default is_commentary <<< "$first_line"
      SUBTITLE_SELECTION_MAP_ARGS+=("-map" "0:$idx")
      ((SUBTITLE_INTERNAL_COUNT+=1))
      SUBTITLE_SELECTED_INDEXES+=" $idx"
      echo "  → Keeping subtitle track $idx: $lang ($codec) [fallback]"
    fi
  fi
}

# Check if a sidecar file matches a video file according to our discovery rules
is_sidecar_match() {
  local video="$1"
  local sidecar="$2"
  
  local fname; fname="$(basename "$video")"
  local base="${fname%.*}"
  
  local stem; stem="$(basename "$sidecar")"; stem="${stem%.*}"
  local rest=""
  
  if [[ "$stem" == "$base" ]]; then
      rest=""
  elif [[ "$stem" == "$base"* ]]; then
      local next_char="${stem:${#base}:1}"
      case "$next_char" in
        .|_|-|\ |\(|\)|\[|\]) ;;
        *) return 1 ;;
      esac
      rest="${stem:${#base}}"
  else
      return 1
  fi
  
  local lang="" forced=0 sdh=0 commentary=0
  local lower="$rest"; lower="$(to_lower "$lower")"
  local -a __tokens=()
  IFS='._- ()[]' read -r -a __tokens <<< "$rest"
  local tk
  for tk in "${__tokens[@]-}"; do
      [[ -z "$tk" ]] && continue
      [[ -z "$lang" ]] && lang="$(map_lang "$tk")"
      case "$(to_lower "$tk")" in
        forced|forzato|forzati|zwangs|obligatoire) forced=1 ;;
        sdh|cc|hi|hearing|hearingimpaired|hearing-impaired|hearing_impaired) sdh=1 ;;
        commentary|commento|kommentar|comentario) commentary=1 ;;
      esac
  done
  [[ -z "$lang" ]] && lang="und"

  # Safety: If suffix exists but contains no recognized tags, treat as false positive
  if [[ -n "$rest" ]]; then
      if [[ "$lang" == "und" && "$forced" -eq 0 && "$sdh" -eq 0 && "$commentary" -eq 0 ]]; then
        return 1
      fi
  fi
  
  return 0
}

discover_external_subs() {
  local video="$1"
  local dir; dir="$(dirname "$video")"
  local fname; fname="$(basename "$video")"
  local base="${fname%.*}"
  local prefer_sdh="${PREFER_SDH:-0}"
  local keep_bitmap="${KEEP_BITMAP_SUBS:-0}"

  local old_nullglob
  shopt -q nullglob && old_nullglob=1 || old_nullglob=0
  shopt -s nullglob

  local candidates=""
  local f stem rest ext lang forced sdh commentary
  for f in "$dir/$base"*; do
    [[ -f "$f" ]] || continue
    ext="$(to_lower "${f##*.}")"
    case "$ext" in
      srt|ass|ssa|vtt) ;;
      sup|idx)
        [[ "$keep_bitmap" == "1" ]] || continue
        ;;
      *) continue ;;
    esac
    if [[ "$ext" == "idx" ]]; then
      local sub_pair="${f%.*}.sub"
      local sub_pair_upper="${f%.*}.SUB"
      [[ -f "$sub_pair" || -f "$sub_pair_upper" ]] || continue
    fi
    stem="$(basename "$f")"; stem="${stem%.*}"
    if [[ "$stem" == "$base" ]]; then
      rest=""
    elif [[ "$stem" == "$base"* ]]; then
      local next_char="${stem:${#base}:1}"
      case "$next_char" in
        .|_|-|\ |\(|\)|\[|\]) ;;
        *) continue ;;
      esac
      rest="${stem:${#base}}"
    else
      continue
    fi
    lang=""; forced=0; sdh=0; commentary=0
    local lower="$rest"; lower="$(to_lower "$lower")"
    local -a __tokens=()
    IFS='._- ()[]' read -r -a __tokens <<< "$rest"
    local tk
    for tk in "${__tokens[@]-}"; do
      [[ -z "$tk" ]] && continue
      [[ -z "$lang" ]] && lang="$(map_lang "$tk")"
      case "$(to_lower "$tk")" in
        forced|forzato|forzati|zwangs|obligatoire) forced=1 ;;
        sdh|cc|hi|hearing|hearingimpaired|hearing-impaired|hearing_impaired) sdh=1 ;;
        commentary|commento|kommentar|comentario) commentary=1 ;;
      esac
    done
    [[ -z "$lang" ]] && lang="und"

    # Safety: If suffix exists but contains no recognized tags, treat as false positive (e.g. "Movie - Sequel.srt")
    if [[ -n "$rest" ]]; then
      if [[ "$lang" == "und" && "$forced" -eq 0 && "$sdh" -eq 0 && "$commentary" -eq 0 ]]; then
        continue
      fi
    fi

    candidates+="${f}|${lang}|${forced}|${sdh}|${commentary}|${ext}"$'\n'
  done

  [[ "$old_nullglob" -eq 0 ]] && shopt -u nullglob

  if [[ -z "$candidates" ]]; then
    return 0
  fi

  printf '%s' "$candidates"
}

build_subtitle_plan() {
  local video="$1"
  local probe_data="${2:-}"
  
  # 1. Gather Candidates
  local internal_raw
  if [[ -n "$probe_data" ]]; then
    internal_raw="$(probe_internal_subs_from_data "$probe_data")"
    if [[ -z "$internal_raw" ]]; then
      internal_raw="$(probe_internal_subs "$video")"
    fi
  else
    internal_raw="$(probe_internal_subs "$video")"
  fi
  
  local external_raw
  external_raw="$(discover_external_subs "$video")"
  
  local combined_list=""
  
  # Parse Internal
  # Format: index|codec|lang|title|default|forced|hearing_impaired
  if [[ -n "$internal_raw" ]]; then
    while IFS='|' read -r idx codec lang title def forced sdh; do
      [[ -z "$idx" ]] && continue
      [[ "$idx" =~ ^[0-9]+$ ]] || continue
      local mapped_lang; mapped_lang="$(map_lang "$lang")"
      [[ -z "$mapped_lang" ]] && mapped_lang="$(normalize_lang "$lang")"
      local is_comm=0; is_commentary_title "$title" && is_comm=1
      local is_forced=0; [[ "$forced" == "1" ]] && is_forced=1
      local is_sdh=0; [[ "$sdh" == "1" ]] && is_sdh=1
      local is_def=0; [[ "$def" == "1" ]] && is_def=1
      
      # source|id|lang|forced|sdh|commentary|codec|default
      combined_list+="int|${idx}|${mapped_lang}|${is_forced}|${is_sdh}|${is_comm}|${codec}|${is_def}"$'\n'
    done <<< "$internal_raw"
  fi
  
  # Parse External
  # Format: path|lang|forced|sdh|commentary|ext
  if [[ -n "$external_raw" ]]; then
    while IFS='|' read -r path lang forced sdh comm ext; do
      [[ -z "$path" ]] && continue
      # source|id|lang|forced|sdh|commentary|codec|default
      combined_list+="ext|${path}|${lang}|${forced}|${sdh}|${comm}|${ext}|0"$'\n'
    done <<< "$external_raw"
  fi
  
  [[ -z "$combined_list" ]] && return 0
  
  # 2. Score Candidates
  local ranked_list=""
  local prefer_sdh="${PREFER_SDH:-0}"
  
  while IFS='|' read -r source id lang forced sdh comm codec def; do
    [[ -z "$source" ]] && continue
    
    # Calculate Score (Lower is better)
    local score=0
    local policy_rank
    policy_rank="$(subtitle_policy_rank "$lang" "$forced" "$def" "$comm" "$codec")"
    score=$((score + policy_rank))
    local source_rank=1
    local id_key=""
    
    # Origin Score & Tie-Break Prep
    if [[ "$source" == "ext" ]]; then
      source_rank=1 # Prefer Internal on ties (unless score differs)
      id_key="$(basename "$id")"
      
      if is_bitmap_sidecar_ext "$codec"; then
        if [[ "${KEEP_BITMAP_SUBS:-0}" != "1" ]]; then
          continue
        fi
        score=$((score + 200))
      else
        if [[ "${PREFER_EXTERNAL_SUBS:-1}" == "1" ]]; then
          score=$((score + 0))
        else
          score=$((score + 100))
        fi
      fi
    else
      source_rank=0 # Internal preferred on ties
      printf -v id_key "%05d" "$id"
      
      if is_text_codec "$codec"; then
        score=$((score + 100))
      else
        if [[ "${KEEP_BITMAP_SUBS:-0}" == "0" ]]; then
             continue # Skip this candidate
        fi
        score=$((score + 200))
      fi
    fi
    
    # Tie-Break Key: source_rank + id_key
    # Ensures deterministic order when scores are equal
    local tie_key="${source_rank}:${id_key}"
    
    # SDH Score
    if [[ "$prefer_sdh" -eq 1 ]]; then
      [[ "$sdh" -eq 0 ]] && score=$((score + 50))
    else
      [[ "$sdh" -eq 1 ]] && score=$((score + 50))
    fi
    
    # Codec Specific Score (Tie-breaker for external mainly)
    case "$codec" in
      srt|subrip) score=$((score + 0)) ;;
      vtt|webvtt) score=$((score + 10)) ;;
      ass|ssa) score=$((score + 20)) ;;
      sup|idx) score=$((score + 0)) ;;
      *) score=$((score + 30)) ;;
    esac
    
    # Default Score (Internal tie-breaker)
    [[ "$def" -eq 1 ]] && score=$((score - 5))
    
    # Rank line: score|tie_key|source|id|lang|forced|sdh|comm|codec
    ranked_list+="${score}|${tie_key}|${source}|${id}|${lang}|${forced}|${sdh}|${comm}|${codec}"$'\n'
  done <<< "$combined_list"
  
  # 3. Select Winners
  # Slots:
  # - Commentary: Keep all (or follow policy)
  # - Eng/Ita: 1 Normal, 1 Forced
  # - Others: 1 Forced
  
  local CHOSEN_KEYS=""
  local DEFAULT_ASSIGNED=0
  
  # Sort by score ascending, then by tie_key ascending
  local sorted_list
  sorted_list="$(echo "$ranked_list" | sort -t '|' -k1,1n -k2,2)"
  
  while IFS='|' read -r score tie_key source id lang forced sdh comm codec; do
    [[ -z "$score" ]] && continue
    
    local keep=0
    
    if [[ "$comm" -eq 1 ]]; then
      keep=1 # Always keep commentary
    elif is_wanted_lang "$lang"; then
      local key_forc="${lang}_forc"
      local key_norm="${lang}_norm"
      
      if [[ "$forced" -eq 1 ]]; then
        if [[ "$CHOSEN_KEYS" != *"$key_forc"* ]]; then
           CHOSEN_KEYS+="$key_forc "
           keep=1
        fi
      else
        if [[ "$CHOSEN_KEYS" != *"$key_norm"* ]]; then
           CHOSEN_KEYS+="$key_norm "
           keep=1
        fi
      fi
    else
      # Other languages: Keep forced only
      if [[ "$forced" -eq 1 ]]; then
         local key="${lang}_forc"
         if [[ "$CHOSEN_KEYS" != *"$key"* ]]; then
           CHOSEN_KEYS+="$key "
           keep=1
         fi
      fi
    fi
    
    if [[ "$keep" -eq 1 ]]; then
      local is_default=0
      # Apply default disposition if requested and it's a normal track (not forced/commentary)
      if [[ "${MARK_NORMAL_SUB_DEFAULT:-0}" == "1" && "$forced" -eq 0 && "$comm" -eq 0 && "$DEFAULT_ASSIGNED" -eq 0 ]]; then
        is_default=1
        DEFAULT_ASSIGNED=1
      fi
      # Output: source|id|lang|forced|codec|is_default
      echo "${source}|${id}|${lang}|${forced}|${codec}|${is_default}"
    fi
  done <<< "$sorted_list"
}
