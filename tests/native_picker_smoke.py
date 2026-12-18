"""Drive the installed preview's real Aqua picker on a disposable CI runner."""
import ctypes as C
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import time


def send_picker_keys(pid, folder):
    quartz = C.CDLL("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics")
    core = C.CDLL("/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation")
    quartz.CGEventCreateKeyboardEvent.argtypes = [C.c_void_p, C.c_uint16, C.c_bool]
    quartz.CGEventCreateKeyboardEvent.restype = C.c_void_p
    quartz.CGEventSetFlags.argtypes = [C.c_void_p, C.c_uint64]
    quartz.CGEventKeyboardSetUnicodeString.argtypes = [
        C.c_void_p, C.c_ulong, C.POINTER(C.c_uint16)
    ]
    quartz.CGEventPostToPid.argtypes = [C.c_int, C.c_void_p]
    core.CFRelease.argtypes = [C.c_void_p]

    def key(code, flags=0, chars=""):
        for down in (True, False):
            event = quartz.CGEventCreateKeyboardEvent(None, code, down)
            if not event:
                raise RuntimeError("Could not allocate a macOS keyboard event")
            try:
                quartz.CGEventSetFlags(event, flags)
                if chars:
                    units = (C.c_uint16 * len(chars))(*map(ord, chars))
                    quartz.CGEventKeyboardSetUnicodeString(event, len(units), units)
                quartz.CGEventPostToPid(pid, event)
            finally:
                core.CFRelease(event)

    # Target only this test process. Do not post system-wide or use the clipboard.
    time.sleep(2)
    key(5, (1 << 20) | (1 << 17))  # Command+Shift+G: Go to Folder
    time.sleep(1)
    for char in folder:
        key(0, chars=char)
    time.sleep(0.5)
    key(36)
    time.sleep(1)
    key(36)


def instrument_tk():
    import tkinter as tk
    from tkinter.scrolledtext import ScrolledText

    make_root = tk.Tk
    folder = Path(os.environ["JELLYFIN_SMOKE_FOLDER"])

    def root_factory(*args, **kwargs):
        root = make_root(*args, **kwargs)
        if root.tk.call("tk", "windowingsystem") != "aqua":
            raise RuntimeError("Native test requires Aqua Tk")

        def drive():
            widgets = root.winfo_children()
            button = next(w for w in widgets if isinstance(w, tk.Button)
                          and w["text"].startswith("Choose folder"))
            label = next(w for w in widgets if isinstance(w, tk.Label))
            output = next(c for w in widgets for c in w.winfo_children()
                          if isinstance(c, ScrolledText))
            root.focus_force()
            key_env = os.environ.copy()
            key_env.pop("PYTHONPATH", None)
            helper = subprocess.Popen(
                [sys.executable, __file__, "--keys", str(os.getpid()), str(folder)],
                env=key_env,
            )
            try:
                button.invoke()  # Real production callback, with no picker override.
            finally:
                if helper.wait(timeout=12):
                    raise RuntimeError("The native keyboard helper failed")

            def observe():
                status = root.getvar(label["textvariable"])
                expected = f"[DRY RUN] Would process: {folder / 'test clip.mkv'}"
                if status == "Preview finished." and expected in output.get("1.0", "end"):
                    Path(os.environ["JELLYFIN_SMOKE_RESULT"]).touch(exist_ok=False)
                    root.destroy()
                else:
                    root.after(100, observe)

            root.after(100, observe)

        root.after(500, drive)
        return root

    tk.Tk = root_factory


def run_smoke(launcher, folder):
    if sys.platform != "darwin" or os.environ.get("GITHUB_ACTIONS") != "true":
        raise SystemExit("Native picker test is limited to GitHub-hosted macOS")
    with tempfile.TemporaryDirectory() as temp:
        sandbox = Path(temp)
        result = sandbox / "preview-finished"
        shutil.copyfile(__file__, sandbox / "sitecustomize.py")
        env = os.environ.copy()
        env.pop("PYTHONHOME", None)
        env.update(
            PYTHONPATH=temp, PYTHONDONTWRITEBYTECODE="1",
            JELLYFIN_SMOKE_FOLDER=str(Path(folder).resolve()),
            JELLYFIN_SMOKE_RESULT=str(result)
        )
        subprocess.run([launcher, "--preview-gui"], env=env, check=True, timeout=40)
        if not result.is_file():
            raise SystemExit("The native chooser did not select the generated fixture")
        print("Installed Aqua picker selected the generated folder and preview finished")


if __name__ == "sitecustomize" and "JELLYFIN_SMOKE_FOLDER" in os.environ:
    instrument_tk()
elif __name__ == "__main__":
    if len(sys.argv) == 4 and sys.argv[1] == "--keys":
        send_picker_keys(int(sys.argv[2]), sys.argv[3])
    else:
        run_smoke(*sys.argv[1:])
