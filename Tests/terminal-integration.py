"""Opt-in macOS test. Opens one real Terminal request and leaves user windows alone.

Run in a logged-in GUI session with no concurrent Terminal actions. Run once with
Terminal already open and once after quitting it yourself to cover both states.
Only window IDs, process/TTY relationships and cwd matches for the target are used.
"""
import argparse
import hashlib
import json
from pathlib import Path
import plistlib
import shutil
import subprocess
import tempfile
import time


ROOT = Path(__file__).resolve().parents[1]


def build_probe(work):
    observer = work / "observe"
    subprocess.run([
        "xcrun", "--sdk", "macosx", "swiftc", "-application-extension",
        *sorted((ROOT / "Sources/Shared").glob("*.swift")),
        ROOT / "Sources/FinderExtension/FinderSync.swift", Path(__file__).with_suffix(".swift"),
        "-o", observer,
    ], check=True)
    app = work / "Probe.app"
    contents = app / "Contents"
    binary = contents / "MacOS/Probe"
    binary.parent.mkdir(parents=True)
    shutil.copyfile(observer, binary)
    binary.chmod(0o755)
    build_id = hashlib.sha256(binary.read_bytes()).hexdigest()[:20]
    (contents / "Info.plist").write_bytes(plistlib.dumps({
        "CFBundleExecutable": "Probe", "CFBundlePackageType": "APPL",
        "CFBundleIdentifier": "local.dirtap.TerminalTest." + build_id,
        "NSExtension": {"NSExtensionPointIdentifier": "com.apple.FinderSync"},
        "LSUIElement": True,
    }))
    rights = work / "sandbox.plist"
    rights.write_bytes(plistlib.dumps({"com.apple.security.app-sandbox": True,
                                      "com.apple.security.application-groups": ["group.local.dirtap.TerminalTest." + build_id]}))
    subprocess.run(["codesign", "--force", "--sign", "-", "--entitlements", rights, app], check=True)
    return observer, binary


def snapshot(observer, target, *, visible_only=False):
    state = json.loads(subprocess.check_output([observer, "--window-ids"]))
    terminal = set(state["pids"])
    descendants = set(terminal)
    process_rows = subprocess.check_output(["/bin/ps", "-ax", "-o", "pid=,ppid=,tty="], text=True)
    rows = [(int(pid), int(ppid), tty) for pid, ppid, tty in
            (line.split() for line in process_rows.splitlines())]
    while True:
        children = {pid for pid, parent, _ in rows if parent in descendants}
        if children.issubset(descendants):
            break
        descendants.update(children)
    ttys = {pid: tty for pid, _, tty in rows if pid in descendants and tty not in {"?", "??", "-"}}
    # A path argument restricts lsof to cwd matches for that exact directory.
    matches = subprocess.run(["/usr/sbin/lsof", "-nP", "-a", "-d", "cwd", "-Fp", "--", target],
                             text=True, capture_output=True)
    if matches.returncode not in (0, 1):
        raise RuntimeError(f"lsof exited {matches.returncode}")
    at_target = {int(line[1:]) for line in matches.stdout.splitlines() if line.startswith("p")}
    window_ids = state["visibleWindows"] if visible_only else state["windows"]
    return terminal, set(window_ids), set(ttys.values()), {ttys[pid] for pid in at_target if pid in ttys}


def run(target, selected=False):
    if not target.is_dir():
        raise SystemExit("Choose an existing folder.")
    with tempfile.TemporaryDirectory(prefix="dirtap-terminal-test-") as scratch:
        observer, binary = build_probe(Path(scratch))
        # Include old off-screen windows in the baseline: activating Terminal
        # can reveal one without creating a new window or shell.
        processes, existing_windows, sessions, _ = snapshot(observer, target)
        print("Terminal was " + ("running" if processes else "not running") + ". Sending one folder request.", flush=True)
        mode = "--selected" if selected else "--open"
        subprocess.run([binary, mode, target], cwd=scratch, check=True, timeout=30)
        # Wait beyond first success: a startup window and the requested window
        # can appear at different times. Always sample for the full interval.
        deadline = time.monotonic() + 6
        new_windows = set()
        new_sessions = set()
        while True:
            _, visible_windows, current_sessions, at_target = snapshot(observer, target, visible_only=True)
            new_windows.update(visible_windows - existing_windows)
            new_sessions.update(current_sessions - sessions)
            if time.monotonic() >= deadline:
                break
            time.sleep(0.2)
        counts = len(new_windows), len(new_sessions), len(new_sessions & at_target)
        print("New windows: %d; new terminal sessions: %d; new sessions in requested folder: %d" % counts)
        if counts != (1, 1, 1):
            raise SystemExit("FAIL: expected one new window with one session in the requested folder.")
        print("PASS")
        return {"entry": "selected-folder-menu" if selected else "terminal-service",
                "terminal_was_running": bool(processes), "new_windows": counts[0],
                "new_sessions": counts[1], "sessions_in_folder": counts[2]}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder", nargs="?", type=Path, default=Path.home() / "Desktop")
    parser.add_argument("--selected", action="store_true",
                        help="invoke the Finder selection menu with the folder selected in its parent")
    parser.add_argument("--result", type=Path, help="write measured counts after a successful check")
    args = parser.parse_args()
    result = run(args.folder.expanduser().resolve(), args.selected)
    if args.result:
        args.result.write_text(json.dumps(result, indent=2) + "\n")
