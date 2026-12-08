# Codex Run Status

_Last updated: 2026-12-08_

## Native macOS Tk preview verification (2026-12-08)

The macOS CI matrix runs the same desktop preview tests against Aqua Tk.
They cover the read-only generated-media preview and cancel/restart in one
window. The directory chooser remains mocked; this does not verify its
native dialog or an installed Python/Tk setup on an operator's machine.

## Relay completed CI for enrolled pull requests (2026-12-08)

The default-branch relay emits a wake signal for a completed `CI` or
`Release Dry Run` attempt on an enrolled same-repository PR. It does not
alter required checks, publish packages, run PR code, or merge. Local YAML,
Bash and ten mock API scenarios passed; live delivery requires the relay on
main and a new enrolled PR with completed checks.

## MILESTONE-4 preparation: interpret padded policy numbers as decimal (2026-12-08)

A target height of `080` previously triggered Bash octal arithmetic and
allowed the converter to remux a 96p clip above the requested limit.
Decimal policy values now discard leading zeroes without changing profile
defaults. Installed CLI coverage verifies 80p H.264 output, unchanged
source bytes, and that `000` still disables the height limit.

## MILESTONE-4 preparation: identify a directory at the output path (2026-12-08)

Preview now reports a directory occupying a planned file path as skipped.
Conversion rejects it before starting FFmpeg, even with overwrite enabled.
A generated installed-CLI check preserves the source, directory contents,
and processed index. The final publish-time destination check still runs.

## MILESTONE-4 preparation: preserve an output on failed overwrite (2026-12-08)

An opted-in overwrite previously sent FFmpeg directly to the existing
output path and could erase a valid output on failure. Remux and transcode
now write beside the destination, validate the staged file, and then publish
it. A generated installer check forces FFmpeg to fail after producing
partial bytes, verifies the prior output, source and index remain intact,
and retries successfully. Normal failure cleanup removes only the stage.

## MILESTONE-4 preparation: refuse in-place output (2026-12-08)

An input MKV previously appeared in a preview targeting its own path when
the operator chose the scan directory for output. Both modes now reject
that configuration before writing anything, including an alternate
directory spelling or symlink. An individual destination linked to its
source is also skipped with overwrite enabled; the source and processed
index stay unchanged. Normal separate and nested output roots are unchanged.

## MILESTONE-4 preparation: distinguish attached cover art from video (2026-12-08)

Generated audio with an attached PNG cover previously appeared as a video
transcode. Both the cached probe and the fallback now disregard cover art,
and FFmpeg maps only the first real video stream. Isolated installer checks
skip cover-only audio in preview, reject it in conversion without marking
it processed, and verify a video with attached art still encodes both real
frames to H.264. Source bytes and deletion defaults are unchanged.

## MILESTONE-4 preparation: cancel a desktop preview without closing (2026-12-08)

The desktop preview can stop an active scan without closing the window.
The folder picker is re-enabled after the process ends and the user can
start another preview. Partial output stays visible until the next scan.
The Tk regression exercises cancellation of a controlled child, then a
second scan. The existing generated-media test still verifies the actual
CLI preview is read-only. No conversion or deletion controls were added.

## MILESTONE-4 preparation: exclude audio-only inputs from a video run (2026-12-08)

A generated audio-only Matroska file previously appeared in the preview
as a video transcode. The installed CLI now skips it in preview and
returns an error when conversion is requested. Both checks preserve its
bytes and the processed index and create no media output. A readable
video found by either the batch probe or the existing fallback remains
eligible for the usual codec policy. No changes to deletion defaults.

## MILESTONE-4 preparation: identify inputs skipped by an existing output (2026-12-08)

Preview and conversion report the source and destination together when an
existing output prevents conversion. The installed CLI test uses generated
MP4 and MKV clips with the same basename. Both modes name the skipped MP4
and preserve the existing MKV, its inode and modification time, the
processed index, and the original. This changes only the skip message,
not destination naming, overwrite policy or parallel scheduling.

## MILESTONE-4 preparation: Installed CLI failed-input recovery (2026-12-08)

An invalid generated file must fail without leaving a converted file,
changing its source, or being added to the processed index. Replacing it
with a generated video at the same path allows a fresh invocation to
convert it, record success once, and preserve the earlier output and source.
This is isolated package verification, not a release.

## MILESTONE-4 preparation: Installed CLI repeat-run safety (2026-12-07)

A second explicit conversion in a fresh installed CLI process skips the
same generated input using the first run's processed index. The test
compares source, output and index bytes and checks the output inode and
modification time to detect rewriting. This is one release-readiness check,
not a release or a declaration that all release gates are complete.

## MILESTONE-3: Installed CLI conversion smoke (2026-12-07)

From outside the checkout with a clean environment, the isolated installer
check now previews a one-second generated clip using CLI defaults, checks
that no output or log directory is created, then opts in to conversion.
Independent ffprobe verifies one H.264 video stream in a one-second
Matroska file. Both runs compare the source byte-for-byte, with deletion
left at its default. This is a package check, not a release or a native
GUI validation.

## MILESTONE-3: Installed preview bridge smoke (2026-12-07)

The isolated installer check reuses the preview bridge suite against the
modules in the installed tarball from outside the checkout. The real CLI
previews a generated clip via the installed bridge, preserves its checksum,
and creates no conversion output or logs. No display, deployment, or release.

## MILESTONE-3: Optional installed preview launcher (2026-12-07)

The release tarball already contains the preview script. The installed
launcher can now dispatch its explicit `--preview-gui` subcommand with Python
3 and Tk, while the normal CLI and installer still do not require either.
The new isolated installer check failed on the previous wrapper and passes
with the launcher: packaged help resolves from outside the checkout, and
`--preview-gui --delete` is rejected. PR #78 merged at `7bace88`; main CI
#208 and packaging dry run #96 passed on Linux and macOS. No release.

## MILESTONE-2: Graphical preview acceptance gate (2026-12-07)

A Linux CI check opens the real Tk window on a virtual display. It exercises
picker cancellation and scripted acceptance, then checks live CLI output,
button state, source checksum, and absence of new output or logs. It does not
exercise the native macOS folder picker. M2 graphical acceptance passed in PR #77 and main CI #205 at `3accf74`
with packaging dry run #94. The Linux/macOS bridge and CLI checks passed.

The optional desktop preview landed in PR #76 at `cc18982`; main CI #202
and packaging dry run #92 passed.

## MILESTONE-2: Source-checkout desktop preview (2026-12-07)

The Tk window picks a folder, displays the canonical CLI's output and status,
and can stop its active preview on close. It cannot convert or delete. A new
headless CI test checks argument and guard handling, real preview via generated
media with no output or log writes, CLI errors, and stopping a background
preview. The native Tk interaction still requires a display check. CLI-only
installer and release packaging are unchanged.

The read-only CLI prerequisite landed in PR #75. Linux/macOS CI #199 and
packaging dry run #90 passed on main at `0b608df`.

## MILESTONE-2: Read-only preview contract (2026-12-07)

The thin GUI can use the canonical CLI preview without creating output, logs,
or processed locks. Preview still reads existing processed state and outputs;
it does not wait for concurrent conversions or verify destination writability.
Strict preview preflight checks free space using the nearest existing path.
Real conversion and the explicit writable self-check are unchanged.
`test_cli_dry_run_does_not_create_output_or_logs` failed on the prior runtime
and now exercises both a fresh destination and prior processed state.
The GUI is not part of this slice.

M1B closed: PR #74 landed at `854d67e`; Linux/macOS CI #194 and packaging
dry run #87 passed on main.

## MILESTONE-1B: M1-C07 subtitle dispositions (2026-12-07)

`test_cli_preserves_only_planned_subtitle_dispositions` remuxes a generated MKV
twice. The source forced Russian cue also carries a default flag; both outputs
contain only the planned flags in order: English default, Italian neither,
Russian forced. FFprobe verifies the H.264 Matroska output, duration, subtitle
codec/language/flags, and the test checks all three decoded cues plus the
unchanged input checksum. No runtime changes. Hosted Linux and macOS results
are required to close M1B.

C06 landed in PR #73. Linux/macOS CI #191 and packaging dry run #85 passed
on main at `be64dc3`.

## MILESTONE-1B: M1-C06 interleaved audio/subtitle mapping (2026-12-07)

The generated CLI fixture interleaves four audio and two subtitle tracks so their
per-type ordinals differ from absolute stream IDs. The remux keeps Italian main,
Russian commentary and English main audio in source order, drops Russian main
audio, and retains English and Italian subtitle cues in planned order. FFprobe
checks codecs, container, duration and stream metadata; encoded audio hashes and
decoded cues verify the payloads. The input checksum is unchanged. This adds
coverage without changing runtime behavior. C07 was still open at that checkpoint.

C05 landed in PR #72. Linux/macOS CI #188 and packaging dry run #83 passed on
main at `45cf603`.

## MILESTONE-1B: M1-C05 unknown-language subtitles (2026-12-06)

`./tests/run.sh tests/suite_ffmpeg.sh` converts two generated inputs with
the same cues in different orders. Both keep the tagged English cue first,
retain the untagged forced cue, and drop the untagged normal cue even when
its title says English. ffprobe verifies the forced flag and both selected
payloads identify the correct input; input checksums are unchanged. At that
checkpoint, C06 and C07 remained open.

## MILESTONE-1A closure

C01–C04 landed in PRs #68–#71. Linux/macOS CI #185 and packaging dry run
#81 passed on main at `8f447e7`. The follow-up tranche covers C05–C07.

## MILESTONE-1A: M1-C04 commentary and SDH coverage (2026-12-06)

`./tests/run.sh tests/suite_ffmpeg.sh` converts a generated Matroska with
standard English, hearing-impaired English and Russian commentary subtitles.
With SDH preference off or on, the Russian commentary remains non-default
and the selected English cue is the corresponding standard or SDH track.
ffprobe confirms track order and default flags; decoded cues identify the
winners. The source checksum is unchanged. This covers C04 without changing
converter behavior, completing local CLI evidence for the C01–C04 tranche.

## MILESTONE-1A: M1-C03 bitmap versus text coverage (2026-12-06)

`./tests/run.sh tests/suite_ffmpeg.sh` converts a generated Matroska with a
synthetic English PGS bitmap three ways. With bitmap retention disabled,
the output has no subtitle. With it enabled and no sidecar, ffprobe finds
English PGS. Adding an English SRT makes the output keep only the SRT, even
without external preference. The text cue and unchanged source checksums are
verified. This covers C03 without changing converter behavior.

## MILESTONE-1A: M1-C02 mixed subtitle coverage (2026-12-06)

`./tests/run.sh tests/suite_ffmpeg.sh` converts a generated Matroska file with
normal English, Italian and Russian tracks and a forced Russian sidecar.
ffprobe confirms the English and Italian tracks remain normal and the only
Russian track is forced. The decoded Russian text identifies the sidecar;
the video and sidecar checksums are unchanged. This covers C02 without
changing converter behavior.

## MILESTONE-1A: M1-C01 CLI tie-break coverage (2026-12-06)

`./tests/run.sh tests/suite_ffmpeg.sh` exercises two conversions of a generated
Matroska file with two equal-priority English tracks, an equal-priority English
sidecar, and an Italian track. ffprobe verifies English then Italian in both
outputs, and the decoded English caption identifies the first embedded track
as the winner. The test verifies both input checksums are unchanged. This
covers C01 only; it does not close MILESTONE-1A.

## Internal subtitle title delimiter regression (2026-12-03)

On main at `4bbac89`, an embedded subtitle title containing a pipe could shift
the disposition fields and abort selection. Encode the title field in the
diagnostic record and compare the internal probe's flags as literal values.
Both the batched and fallback probes now keep a forced Russian SubRip track with
a pipe and percent in its title. The real CLI mapped input 0:1 to output 0:1
with `forced=1`; independent ffprobe confirmed a 1.000-second H.264 Matroska output,
and the input SHA-256 stayed unchanged. Focused, fast, changed and full checks
passed on Linux (FFmpeg 7.1.5). PR #67 was squash-merged; Linux, macOS and
packaging passed on main (CI #173, Release Dry Run #73). This closes only the
title regression, not the broader MILESTONE-1A matrix.

## Local regression fix (2026-11-20)

The forced-subtitle fallback fix passed local verification on `fix/ffprobe-forced-subtitle-fallback`. The real ffprobe regression test failed against the original CSV fallback and now passes for both empty and video-only batched probe data. A real conversion preserved stream 2 as forced Russian SubRip, after normal English SubRip, and excluded the normal Russian track. The full harness and repository gates passed. See [HANDOFF.md](../../HANDOFF.md) for the exact commands, results, and publication handoff.

## Current task snapshot
- Completed **MILESTONE-1** as planning/review-only (no runtime code changes).
- Defined a representative high-risk runtime validation matrix for deterministic stream-selection, mixed-language subtitle/audio mapping, and ffmpeg mapping confidence.
- Locked explicit acceptance criteria, non-goals, validation entrypoint ordering, and evidence format for runtime implementation milestones.


## Planning refresh (2026-03-14)
- Reconfirmed actual milestone position: **MILESTONE-1 complete**, **MILESTONE-1A active at that checkpoint**.
- Narrowed the next implementation pass to one reviewable M1A slice covering only M1-C01..M1-C04 (deterministic ordering, mixed-language forced/normal behavior, external/internal precedence, commentary/SDH determinism).
- Preserved control-plane and validation order: targeted suites first, then `bash scripts/check-fast.sh`, then `bash scripts/check-changed.sh HEAD~1`, and `bash scripts/check-full.sh` only if justified by changed runtime breadth/risk.
- Kept `docs/project-files/*` as downstream-only (no blocking updates expected unless milestone scope/workflow materially changes).

## Current milestone
- ID: MILESTONE-1B
- Goal: qualify C05–C07 through the CLI; next check C06 audio/subtitle mapping.

## Last completed milestone
- ID: MILESTONE-1A
- Gate result: **Pass (C01–C04 verified in generated CLI conversions).**

## Files touched in MILESTONE-1
- `docs/codex/PLAN.md`
- `docs/codex/STATUS.md`
- `docs/codex/RUNBOOK.md`
- `docs/project-files/validation-summary.md`
- `docs/project-files/workflow-invariants.md`
- `docs/project-files/decision-log.md`

## Validation evidence (MILESTONE-1)
- Pass (inspection-only): reviewed milestone contract alignment against existing v1 boundaries and current test/docs surfaces (`README.md`, `docs/scope.md`, `docs/architecture.md`, `docs/NEXT_STEPS.md`, `tests/suite_selection.sh`, `tests/suite_ffmpeg.sh`, `tests/test_subtitle_mapping.sh`, `tests/test_phase4_mapping.sh`, `tests/test_internal_subtitles.sh`).
- Skipped by milestone design: runtime test execution commands are defined but intentionally not run in this planning-only milestone.

## Ratified MILESTONE-1 contract summary

### Representative edge-case matrix
- **M1-C01:** deterministic tie-break ordering.
- **M1-C02:** mixed-language forced + normal retention/drop behavior.
- **M1-C03:** external/internal precedence (text vs bitmap).
- **M1-C04:** commentary + SDH deterministic handling.
- **M1-C05:** `und` language fallback determinism.
- **M1-C06:** audio/subtitle mapping coherence in ffmpeg mapping graph.
- **M1-C07:** subtitle disposition correctness (`forced/default/none`).

### Acceptance criteria + non-goals
- Criteria: matrix mapped to entrypoints/new-test gaps, explicit command ordering, explicit evidence schema, explicit non-goals, and execution-ready first runtime milestone.
- Non-goals: no runtime code changes, no broad fixture expansion, no product-scope broadening beyond v1 boundaries.

### Validation entrypoints/ordering
1. `./tests/run.sh tests/suite_selection.sh tests/suite_ffmpeg.sh`
2. `./tests/run.sh tests/test_subtitle_mapping.sh tests/test_phase4_mapping.sh tests/test_internal_subtitles.sh`
3. `bash scripts/check-fast.sh`
4. `bash scripts/check-changed.sh HEAD~1`
5. `bash scripts/check-full.sh` (only if justified by runtime breadth/risk)

### Evidence format
- Per command: exact command + pass/fail/skip with reason.
- Per matrix case: mapped test(s), expected/observed proof fragments (`-map`, `-disposition`, ordering), outcome.
- Environment notes: dependency limits and impact.
- Residual risks: uncovered matrix cases/flaky or non-deterministic signals.

## Known risks / follow-ups
- Live preview reports a state snapshot; verify permissions before conversion.
- Preserve representative-matrix discipline to avoid broad, non-v1 test-surface expansion.

## Next step
- Verify read-only preview on Linux/macOS, then wire a thin folder-picker preview to the CLI.
