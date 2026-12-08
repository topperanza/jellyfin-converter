"""Small, preview-only desktop front end for the canonical Jellyfin CLI."""
import argparse
import os
from pathlib import Path
import queue
import signal
import subprocess
import threading

ROOT = Path(__file__).resolve().parent.parent


def start_preview(folder):
    """Run the canonical CLI using the selected folder and enforced safety flags."""
    env = os.environ.copy()
    env.pop("SCAN_DIR", None)
    env.update(DRY_RUN="1", DELETE="0", DELETE_SIDECARS="0", SKIP_DELETE_CONFIRM="0", PARALLEL="1")
    return subprocess.Popen(
        [str(ROOT / "run.sh"), "--dry-run", "--", str(Path(folder).resolve())],
        env=env,
        stdin=subprocess.DEVNULL,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        encoding="utf-8",
        errors="replace",
        start_new_session=True,
    )


def stop_preview(process):
    """Signal the active preview process group; return whether it was signalled."""
    if process.poll() is not None:
        return False
    try:
        os.killpg(process.pid, signal.SIGTERM)
    except ProcessLookupError:
        return False
    return True


def open_window(tk, filedialog, ScrolledText):
    root = tk.Tk()
    root.title("Jellyfin Converter Preview")
    root.geometry("780x500")
    events = queue.SimpleQueue()
    active = None
    cancelled = False
    status = tk.StringVar(value="Preview only. Media files are not changed.")
    output = ScrolledText(root, wrap="word", state="disabled")
    root.columnconfigure(0, weight=1)
    root.rowconfigure(2, weight=1)

    def collect(process):
        with process.stdout as stream:
            for line in stream:
                events.put(line)
        events.put(process.wait())

    def poll():
        nonlocal active, cancelled
        lines = []
        completed = None
        for _ in range(250):
            try:
                event = events.get_nowait()
            except queue.Empty:
                break
            if isinstance(event, int):
                completed = event
                break
            lines.append(event)
        if lines:
            output.configure(state="normal")
            output.insert("end", "".join(lines))
            output.see("end")
            output.configure(state="disabled")
        if completed is None:
            root.after(100, poll)
        else:
            active = None
            button.configure(state="normal")
            cancel_button.configure(state="disabled")
            if cancelled:
                status.set("Preview cancelled.")
                cancelled = False
            else:
                status.set("Preview finished." if completed == 0 else f"Preview failed (exit {completed}).")

    def choose_and_preview():
        nonlocal active
        folder = filedialog.askdirectory(parent=root, title="Choose a folder to preview", mustexist=True)
        if not folder:
            return
        output.configure(state="normal")
        output.delete("1.0", "end")
        output.configure(state="disabled")
        try:
            active = start_preview(folder)
        except OSError as exc:
            status.set(f"Could not start preview: {exc}")
            return
        status.set(f"Previewing: {folder}")
        button.configure(state="disabled")
        cancel_button.configure(state="normal")
        threading.Thread(target=collect, args=(active,), daemon=True).start()
        root.after(100, poll)

    def cancel_preview():
        nonlocal cancelled
        if active is not None and stop_preview(active):
            cancelled = True
            status.set("Cancelling preview…")
        cancel_button.configure(state="disabled")

    def close():
        if active is not None:
            stop_preview(active)
        root.destroy()

    button = tk.Button(root, text="Choose folder and preview…", command=choose_and_preview)
    button.grid(row=0, column=0, sticky="w", padx=12, pady=(12, 4))
    cancel_button = tk.Button(root, text="Cancel preview", command=cancel_preview, state="disabled")
    cancel_button.grid(row=0, column=1, sticky="e", padx=12, pady=(12, 4))
    tk.Label(root, textvariable=status, anchor="w").grid(
        row=1, column=0, columnspan=2, sticky="ew", padx=12
    )
    output.grid(row=2, column=0, columnspan=2, sticky="nsew", padx=12, pady=12)
    root.protocol("WM_DELETE_WINDOW", close)
    root.mainloop()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.parse_args()
    try:
        import tkinter as tk
        from tkinter import filedialog
        from tkinter.scrolledtext import ScrolledText
    except ImportError:
        parser.exit(1, "Tk is required. Check that python3 -m tkinter can open a window.\n")
    try:
        open_window(tk, filedialog, ScrolledText)
    except tk.TclError as exc:
        parser.exit(1, f"Could not open the preview window: {exc}\n")


if __name__ == "__main__":
    main()
