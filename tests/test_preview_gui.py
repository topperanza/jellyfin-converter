"""Headless tests for the GUI's canonical CLI bridge."""
import hashlib
import os
from pathlib import Path
import shutil
import signal
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

from scripts.preview_gui import ROOT, start_preview, stop_preview


class PreviewGuiTests(unittest.TestCase):
    def test_selected_folder_and_guard_flags_override_inherited_values(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp).resolve()
            folder = root / "--no-dry-run with spaces"
            folder.mkdir()
            env = dict(SCAN_DIR="wrong", DRY_RUN="0", DELETE="1", DELETE_SIDECARS="1",
                       SKIP_DELETE_CONFIRM="1", OUTROOT=str(root / "output"))
            with patch.dict(os.environ, env), patch("scripts.preview_gui.subprocess.Popen") as popen:
                start_preview(folder)
            args, kw = popen.call_args
            self.assertEqual(args[0], [str(ROOT / "run.sh"), "--dry-run", "--", str(folder)])
            self.assertNotIn("SCAN_DIR", kw["env"])
            self.assertEqual(kw["env"]["OUTROOT"], env["OUTROOT"])
            for name in ("DRY_RUN", "DELETE", "DELETE_SIDECARS", "SKIP_DELETE_CONFIRM", "PARALLEL"):
                self.assertEqual(kw["env"][name], "1" if name in ("DRY_RUN", "PARALLEL") else "0")

    @unittest.skipUnless(shutil.which("ffmpeg") and shutil.which("ffprobe"), "FFmpeg required")
    def test_preview_runs_real_cli_without_media_or_output_writes(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp).resolve()
            folder = root / "--no-dry-run media"
            folder.mkdir()
            media = folder / "test clip.mkv"
            subprocess.run(
                ["ffmpeg", "-nostdin", "-v", "error", "-f", "lavfi", "-i", "color=s=32x32:r=1:d=1",
                 "-c:v", "mpeg4", str(media)],
                check=True,
                timeout=20,
            )
            before = hashlib.sha256(media.read_bytes()).digest()
            with patch.dict(os.environ, dict(SCAN_DIR="/wrong", DRY_RUN="0", DELETE="1",
                                             DELETE_SIDECARS="1", SKIP_DELETE_CONFIRM="1",
                                             OUTROOT=str(root / "out"), LOG_DIR=str(root / "logs"),
                                             HW_ACCEL="none")):
                with start_preview(folder) as process:
                    try:
                        output, _ = process.communicate(timeout=30)
                    except subprocess.TimeoutExpired:
                        stop_preview(process)
                        raise
            self.assertEqual(process.returncode, 0, output)
            self.assertIn(f"[DRY RUN] Would process: {media}", output)
            self.assertEqual(hashlib.sha256(media.read_bytes()).digest(), before)
            self.assertFalse((root / "out").exists())
            self.assertFalse((root / "logs").exists())

    def test_closing_stops_an_active_preview(self):
        with subprocess.Popen(
            [sys.executable, "-c", "import time; time.sleep(30)"],
            start_new_session=True,
        ) as process:
            try:
                stop_preview(process)
                self.assertEqual(process.wait(timeout=5), -signal.SIGTERM)
            finally:
                if process.poll() is None:
                    process.kill()

    def test_cli_errors_reach_preview(self):
        with tempfile.TemporaryDirectory() as tmp, start_preview(Path(tmp) / "missing") as process:
            try:
                output, _ = process.communicate(timeout=15)
            except subprocess.TimeoutExpired:
                stop_preview(process)
                raise
            self.assertNotEqual(process.returncode, 0, output)
            self.assertIn("Directory does not exist", output)
