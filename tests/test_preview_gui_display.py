"""Desktop smoke for the real Tk event loop (requires a display and FFmpeg)."""
import hashlib
import os
from pathlib import Path
import subprocess
import tempfile
import tkinter as tk
from tkinter import filedialog
from tkinter.scrolledtext import ScrolledText
import unittest
from unittest.mock import patch

from scripts import preview_gui


class PreviewGuiDisplayTests(unittest.TestCase):
    def test_widget_event_loop_runs_and_displays_a_read_only_preview(self):
        with tempfile.TemporaryDirectory() as tmp:
            sandbox = Path(tmp).resolve()
            folder = sandbox / "generated clips"
            folder.mkdir()
            media = folder / "test clip.mkv"
            subprocess.run(
                ["ffmpeg", "-nostdin", "-v", "error", "-f", "lavfi", "-i", "color=s=32x32:r=1:d=1",
                 "-c:v", "mpeg4", str(media)],
                check=True,
                timeout=20,
            )
            before = hashlib.sha256(media.read_bytes()).digest()

            root = tk.Tk()
            errors = []

            def close():
                root.tk.call(root.protocol("WM_DELETE_WINDOW"))

            def on_error(_exc_type, exc, traceback):
                errors.append(exc.with_traceback(traceback))
                close()

            root.report_callback_exception = on_error

            with (
                patch.object(tk, "Tk", return_value=root),
                patch.object(filedialog, "askdirectory", side_effect=["", str(folder)]) as picker,
                patch.object(preview_gui, "start_preview", wraps=preview_gui.start_preview) as bridge,
                patch.dict(os.environ, dict(OUTROOT=str(sandbox / "out"), LOG_DIR=str(sandbox / "logs"),
                                             HW_ACCEL="none", DELETE="1", DRY_RUN="0")),
            ):
                def check_done(button, label, output):
                    if button["state"] == "disabled":
                        root.after(100, check_done, button, label, output)
                        return
                    self.assertEqual(root.getvar(label["textvariable"]), "Preview finished.")
                    self.assertIn(f"[DRY RUN] Would process: {media}", output.get("1.0", "end"))
                    close()

                def click_preview():
                    widgets = root.winfo_children()
                    button = next(widget for widget in widgets if isinstance(widget, tk.Button))
                    label = next(widget for widget in widgets if isinstance(widget, tk.Label))
                    output = next(
                        child for widget in widgets for child in widget.winfo_children()
                        if isinstance(child, ScrolledText)
                    )

                    button.invoke()
                    picker.assert_called_once()
                    bridge.assert_not_called()
                    self.assertEqual(button["state"], "normal")

                    button.invoke()
                    bridge.assert_called_once_with(str(folder))
                    self.assertEqual(button["state"], "disabled")
                    root.after(100, check_done, button, label, output)

                def fail_waiting():
                    errors.append(AssertionError("Tk preview did not finish in 20 seconds"))
                    close()

                root.after_idle(click_preview)
                root.after(20_000, fail_waiting)
                preview_gui.open_window(tk, filedialog, ScrolledText)

            if errors:
                raise errors[0]
            self.assertEqual(hashlib.sha256(media.read_bytes()).digest(), before)
            self.assertFalse((sandbox / "out").exists())
            self.assertFalse((sandbox / "logs").exists())
