# Codex Runbook

Operational commands for long-running Codex tasks in this repository.

Milestone completion is determined by the milestone contract plus the blocking rules in docs/codex/DOC_SYNC_MATRIX.md. Non-blocking documentation hygiene items should be recorded as follow-ups and must not automatically block advancement.

docs/project-files/ exists to generate concise files for upload into this repository’s ChatGPT Project. It is a downstream sync surface, not the primary source of truth for Codex. Code, tests, config, and docs/codex/* govern milestone decisions.

## 1) Start a fresh Codex session
```bash
bash scripts/codex/setup.sh
```

If container state is already warm/resumed:
```bash
bash scripts/codex/maintenance.sh
```

## 2) Read before editing
1. `AGENTS.md`
2. `docs/codex/PLAN.md`
3. `docs/codex/STATUS.md`
4. `docs/codex/REPO_OVERVIEW.md`
5. `docs/codex/WORKFLOW_VERSION.md`
6. `docs/codex/DOC_SYNC_MATRIX.md`
7. Most recent `.codex/checkpoints/MILESTONE-<n>.md`

## 3) Milestone execution loop
1. Identify milestone contract in `docs/codex/PLAN.md`.
2. Implement one milestone-sized change.
3. Run narrow milestone-specific validation first.
4. Run repo validation:
   - `bash scripts/check-fast.sh`
   - `bash scripts/check-changed.sh` (if present and relevant)
   - `bash scripts/check-full.sh` (if justified)
5. Update required docs via `docs/codex/DOC_SYNC_MATRIX.md`.
6. Run milestone gate using milestone contract + DOC_SYNC_MATRIX blocking rules and record pass/follow-ups in `docs/codex/STATUS.md`.
7. If blocked, fix blockers only.
8. Run targeted blocker-closure check.
9. Checkpoint by writing/updating `.codex/checkpoints/MILESTONE-<n>.md`.
10. Commit/push.

## 3a) Milestone ID policy
- Active implementation work must use numbered IDs from `docs/codex/PLAN.md` (`MILESTONE-<n>` in plan order).
- Exceptional documentation-only closures may use non-numbered IDs (for example `MILESTONE-docs-project-files`) but must be listed in `docs/codex/STATUS.md` as additional completed closures, not as the current active milestone.

## 3b) Codex routing (Cloud vs Local app)
Use **Codex Cloud** for:
- next milestone planning
- normal milestone implementation
- milestone gate
- blocker-closure checks
- repo-wide audits
- docs/control-plane work
- release prep review

Use **Codex Local app** for:
- environment-sensitive fixes
- setup / maintenance / validation script work
- hardware/toolchain/platform-sensitive verification
- final local verification
- commit/push

## 3c) Automation/worktree hygiene
- Automations that run against this git repo execute in worktrees.
- Frequent schedules can accumulate many worktrees and stale runs.
- Review and archive old automation runs regularly.
- Avoid overly aggressive schedules; keep cadence intentional.
- Manually test prompts before enabling recurring schedules.

### CI completion wake

Opt in only controlled automation PRs by using a same-repository
`bot/reactive-...` branch targeting `main`. The default-branch relay emits
one GitHub Actions bot comment per completed workflow attempt. A comment is
only a wake signal. Verify the exact head, base, required checks and both
`CI` and `Release Dry Run` before any merge. The fallback scheduled check
remains independent. No workflow trusts PR content or artifacts to post.

If a hosted job is cancelled before any steps or logs appear, do not treat it
as a passing check or as a test failure. Re-run the cancelled job on the same
commit and verify its result in the latest attempt. Leave the merge blocked
if a required job is still cancelled, missing, or incomplete.

## 4) Validation command set
For a read-only operator preview, use `./run.sh --dry-run /path/to/videos`
and capture the console output. This does not test output/log writability.
Use `./run.sh --self-check` only when intentionally checking writable locations;
it can create output and log directories. Preview preflight checks free space
at the nearest existing path when the proposed output directory is absent.

Workflow conformance:
```bash
bash scripts/codex/check-workflow-conformance.sh
```

Fast validation:
```bash
bash scripts/check-fast.sh
```

Desktop preview bridge:
```bash
python3 -m unittest discover -s tests -p test_preview_gui.py
```

The Linux CI job also runs the real Tk event loop under Xvfb with a generated
clip and scripted folder selection. To repeat on Linux with Tk, Xvfb, xauth
and FFmpeg installed:
```bash
xvfb-run -a /usr/bin/python3 -m unittest discover -s tests -p test_preview_gui_display.py -v
```

With a graphical Linux or macOS session, launch
`python3 scripts/preview_gui.py` from the checkout and choose a disposable
folder with generated media. Verify that cancelling the picker starts nothing,
a selected clip is listed in the preview, and no new output or log directory
appears. For a longer preview, select **Cancel preview**, verify the process
ends, and preview another folder without reopening the window. Closing the
window during a preview must also stop the process. No real library is needed.

Milestone-targeted validation:
```bash
./tests/run.sh <suite-or-pattern>...
```

Changed-file validation (recommended explicit base ref):
```bash
bash scripts/check-changed.sh HEAD~1
```

Full validation before milestone/final handoff:
```bash
bash scripts/check-full.sh
```

Use the active milestone command block in `docs/codex/PLAN.md` to select exact targeted suites.

For runtime mapping-confidence milestones (MILESTONE-1 contract), execute in this exact order:
```bash
./tests/run.sh tests/suite_selection.sh tests/suite_ffmpeg.sh
./tests/run.sh tests/test_subtitle_mapping.sh tests/test_phase4_mapping.sh tests/test_internal_subtitles.sh
bash scripts/check-fast.sh
bash scripts/check-changed.sh HEAD~1
# only if justified by changed runtime breadth/risk
bash scripts/check-full.sh
```

Evidence logging requirement (status/checkpoint):
- command + pass/fail/skip reason
- matrix-case mapping + proof fragments (`-map`, `-disposition`, ordering)
- environment limitations and residual risks

Example for subtitle ranking milestones:
```bash
./tests/run.sh tests/suite_selection.sh tests/suite_ffmpeg.sh
```

## 5) Checkpoint template
Create `.codex/checkpoints/MILESTONE-<n>.md` with:
- Goal and completion criteria
- Files changed
- Commands run
- Results (pass/fail/skip + reason)
- Risks and next step

## 6) Handoff checklist
- Working tree clean except intended changes.
- `docs/codex/STATUS.md` reflects latest command evidence.
- Required docs are updated per `docs/codex/DOC_SYNC_MATRIX.md`; non-blocking items are tracked as follow-ups.
- Checkpoint file is present for the completed milestone.
- Final validation command output is captured in task summary.


## Installed desktop preview smoke

Build artifacts into a disposable directory with `scripts/package_release.sh DIR`
and run `scripts/validate_installer.sh DIR`. The latter installs into an isolated
directory and verifies both the existing CLI and the optional preview launcher
through its installed symlink from outside the checkout. The preview check needs
Python 3 but no Tk or display; `--preview-gui --help` exits before importing Tk.
The installer check also runs the headless bridge tests against the installed
script with a generated clip, checking no media, output, or log writes.
An installed operator can run `jellyfin-converter --preview-gui`; check
`python3 -m tkinter` if a window does not open. Use generated media only for smoke tests.

The CI desktop suite uses Xvfb on Linux and requires Aqua Tk on hosted macOS.
It checks the preview window and cancellation with a generated fixture and a
substituted directory chooser; it does not qualify the native picker dialog.
