"""Desktop smoke for the real Tk event loop (requires a display and FFmpeg)."""
import hashlib
import os
from pathlib import Path
import signal
import subprocess
import sys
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
                    button = next(
                        widget for widget in widgets
                        if isinstance(widget, tk.Button) and widget["text"].startswith("Choose")
                    )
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


    def test_cancel_active_preview_without_closing_and_start_another(self):
        root = tk.Tk()
        errors = []
        processes = []

        def start(_folder):
            code = ("import time; print('Partial preview', flush=True); time.sleep(30)"
                    if not processes else "print('New preview', flush=True)")
            process = subprocess.Popen(
                [sys.executable, "-c", code], stdout=subprocess.PIPE,
                text=True, start_new_session=True,
            )
            processes.append(process)
            return process

        def close():
            root.tk.call(root.protocol("WM_DELETE_WINDOW"))

        def on_error(_exc_type, exc, traceback):
            errors.append(exc.with_traceback(traceback))
            close()

        def wait_until(predicate, next_step):
            if predicate():
                next_step()
            else:
                root.after(30, wait_until, predicate, next_step)

        def exercise():
            buttons = {widget["text"]: widget for widget in root.winfo_children()
                       if isinstance(widget, tk.Button)}
            choose = buttons["Choose folder and preview…"]
            cancel = buttons["Cancel preview"]
            label = next(widget for widget in root.winfo_children() if isinstance(widget, tk.Label))
            output = next(
                child for widget in root.winfo_children() for child in widget.winfo_children()
                if isinstance(child, ScrolledText)
            )
            status = lambda: root.getvar(label["textvariable"])
            displayed = lambda: output.get("1.0", "end")

            def finish():
                self.assertEqual(status(), "Preview finished.")
                self.assertIn("New preview", displayed())
                self.assertNotIn("Partial preview", displayed())
                self.assertEqual(cancel["state"], "disabled")
                close()

            def restart():
                self.assertEqual(status(), "Preview cancelled.")
                self.assertIn("Partial preview", displayed())
                self.assertEqual(processes[0].returncode, -signal.SIGTERM)
                choose.invoke()
                wait_until(lambda: choose["state"] == "normal", finish)

            def cancel_active():
                self.assertEqual(choose["state"], "disabled")
                self.assertEqual(cancel["state"], "normal")
                cancel.invoke()
                self.assertEqual(cancel["state"], "disabled")
                self.assertEqual(choose["state"], "disabled")
                self.assertEqual(status(), "Cancelling preview…")
                wait_until(lambda: choose["state"] == "normal", restart)

            self.assertEqual(cancel["state"], "disabled")
            choose.invoke()
            wait_until(lambda: "Partial preview" in displayed(), cancel_active)

        def fail_waiting():
            on_error(None, AssertionError("Cancel/restart did not finish in 20 seconds"), None)

        root.report_callback_exception = on_error
        with tempfile.TemporaryDirectory() as folder:
            try:
                with (
                    patch.object(tk, "Tk", return_value=root),
                    patch.object(filedialog, "askdirectory", return_value=folder),
                    patch.object(preview_gui, "start_preview", side_effect=start),
                ):
                    root.after_idle(exercise)
                    root.after(20_000, fail_waiting)
                    preview_gui.open_window(tk, filedialog, ScrolledText)
            finally:
                for process in processes:
                    preview_gui.stop_preview(process)
                    process.wait(timeout=5)
                    process.stdout.close()
        if errors:
            raise errors[0]
        self.assertEqual(len(processes), 2)
