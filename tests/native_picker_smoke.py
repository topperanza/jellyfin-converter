"""Drive the installed preview's real Aqua picker on a disposable CI runner."""
import ctypes as C
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import time
import traceback


def trace(message):
    print(f"Native picker smoke: {message}", file=sys.stderr, flush=True)


def send_picker_keys(pid, folder):
    quartz = C.CDLL("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics")
    core = C.CDLL("/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation")
    # Permission reporting is diagnostic: posting to a PID may behave
    # differently from posting to the global event stream.
    preflight = quartz.CGPreflightPostEventAccess
    preflight.argtypes = []
    preflight.restype = C.c_bool
    trace(f"keyboard helper target PID {pid}; event-post preflight={preflight()}")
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

    focus_helper = os.environ["JELLYFIN_SMOKE_FOCUS_HELPER"]

    def verify_focus(stage, *args):
        subprocess.run([focus_helper, str(pid), stage, *args], check=True, timeout=4)

    # Target only this test process. Do not post system-wide or use the clipboard.
    time.sleep(2)
    verify_focus("before-go-to-folder")
    key(5, (1 << 20) | (1 << 17))  # Command+Shift+G: Go to Folder
    time.sleep(1)
    verify_focus("after-go-to-folder")
    for char in folder:
        key(0, chars=char)
    time.sleep(0.5)
    verify_focus("verify-entered-path", folder)
    key(36)
    time.sleep(1)
    verify_focus("before-final-return")
    key(36)
    trace("keyboard helper posted the final Return to the test process")


def instrument_tk():
    import tkinter as tk
    from tkinter import filedialog
    from tkinter.scrolledtext import ScrolledText

    make_root = tk.Tk
    folder = Path(os.environ["JELLYFIN_SMOKE_FOLDER"])
    askdirectory = filedialog.askdirectory
    selected_fixture = False

    def trace_directory(*args, **kwargs):
        nonlocal selected_fixture
        trace("entering the real Aqua folder chooser")
        selected = askdirectory(*args, **kwargs)
        selected_fixture = bool(selected) and Path(selected).resolve() == folder
        if not selected:
            trace("native folder chooser returned no selection")
        elif not selected_fixture:
            trace("native folder chooser returned an unexpected directory")
        else:
            trace("native folder chooser returned the expected synthetic directory")
        return selected

    filedialog.askdirectory = trace_directory

    def root_factory(*args, **kwargs):
        root = make_root(*args, **kwargs)
        if root.tk.call("tk", "windowingsystem") != "aqua":
            raise RuntimeError("Native test requires Aqua Tk")
        trace("Aqua root created")

        def fail_callback(exc_type, exc_value, exc_traceback):
            trace("Tk callback failed")
            traceback.print_exception(exc_type, exc_value, exc_traceback)
            root.quit()

        root.report_callback_exception = fail_callback

        def drive():
            widgets = root.winfo_children()
            button = next(w for w in widgets if isinstance(w, tk.Button)
                          and w["text"].startswith("Choose folder"))
            label = next(w for w in widgets if isinstance(w, tk.Label))
            output = next(c for w in widgets for c in w.winfo_children()
                          if isinstance(c, ScrolledText))
            root.focus_force()
            trace(f"GUI requested focus; Tk window viewable={bool(root.winfo_viewable())}")
            key_env = os.environ.copy()
            key_env.pop("PYTHONPATH", None)
            helper = subprocess.Popen(
                [sys.executable, __file__, "--keys", str(os.getpid()), str(folder)],
                env=key_env,
            )
            try:
                button.invoke()  # Production callback still calls the real picker.
            finally:
                if helper.wait(timeout=22):
                    raise RuntimeError("The native keyboard helper failed")

            def observe():
                status = root.getvar(label["textvariable"])
                expected = f"[DRY RUN] Would process: {folder / 'test clip.mkv'}"
                if status == "Preview finished.":
                    matched = expected in output.get("1.0", "end")
                    trace(f"preview finished; expected dry-run row={matched}")
                    if matched and selected_fixture:
                        Path(os.environ["JELLYFIN_SMOKE_RESULT"]).touch(exist_ok=False)
                    root.destroy()
                elif status.startswith(("Preview failed", "Could not start preview", "Preview cancelled")):
                    trace(f"terminal preview status: {status}")
                    root.destroy()
                elif status == "Preview only. Media files are not changed.":
                    trace("chooser callback returned without starting preview")
                    root.destroy()
                else:
                    root.after(100, observe)

            root.after(100, observe)

        root.after(500, drive)
        return root

    tk.Tk = root_factory
    trace(f"installed GUI smoke hook loaded inside PID {os.getpid()} using {sys.executable}")


def run_smoke(launcher, folder):
    if (sys.platform != "darwin" or os.environ.get("GITHUB_ACTIONS") != "true"
            or os.environ.get("RUNNER_ENVIRONMENT") != "github-hosted"):
        raise SystemExit("Native picker test is limited to GitHub-hosted macOS")
    with tempfile.TemporaryDirectory() as temp:
        sandbox = Path(temp)
        result = sandbox / "preview-finished"
        focus_helper = sandbox / "picker-focus"
        subprocess.run(
            ["xcrun", "swiftc", str(Path(__file__).with_name("native_picker_focus.swift")),
             "-o", str(focus_helper)],
            check=True, timeout=60,
        )
        shutil.copyfile(__file__, sandbox / "sitecustomize.py")
        env = os.environ.copy()
        env.pop("PYTHONHOME", None)
        env.update(
            PYTHONPATH=temp, PYTHONDONTWRITEBYTECODE="1",
            JELLYFIN_SMOKE_FOLDER=str(Path(folder).resolve()),
            JELLYFIN_SMOKE_FOCUS_HELPER=str(focus_helper),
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
