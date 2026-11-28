"""HOST-01 real GUI integration, via `python3 Tests/folder-access.py --real-apps`.

The test starts VS Code only when there is no existing instance, using a fresh
profile. iTerm may already be running. Leave both apps idle during measurement.
The run prints the exact test folders and Code profile directory. After closing
the test windows yourself, those named test folders and profile can be discarded.
"""

import json
from pathlib import Path
import subprocess
import tempfile
import time
from urllib.parse import unquote, urlsplit


CODE = "com.microsoft.VSCode"
ITERM = "com.googlecode.iterm2"
TERMINAL = "com.apple.Terminal"


def snapshot(observer):
    return json.loads(subprocess.check_output([observer, "--observe"], timeout=5))


def code_received_folder(profile, target):
    # Only this run's fresh VS Code user-data-dir is ever inspected.
    for record in (profile / "User/workspaceStorage").glob("*/workspace.json"):
        try:
            entry = json.loads(record.read_text())
        except (FileNotFoundError, json.JSONDecodeError):
            continue
        url = urlsplit(entry.get("folder", ""))
        if url.scheme == "file" and Path(unquote(url.path)).resolve() == target:
            return True
    return False


def iterm_terminals(owners):
    rows = subprocess.check_output(["/bin/ps", "-ax", "-o", "pid=,ppid=,tty="], text=True, timeout=3)
    table = {int(pid): (int(parent), tty) for pid, parent, tty in
             (line.split() for line in rows.splitlines())}
    terminals = {}
    for pid, (_, tty) in table.items():
        if tty in {"?", "??", "-"}:
            continue
        ancestor = pid
        while ancestor > 1 and ancestor in table:
            if ancestor in owners:
                terminals[pid] = tty
                break
            ancestor = table[ancestor][0]
    return terminals


def iterm_sessions_in_folder(target, terminals):
    # Ask only which processes have this unique, empty test folder as their cwd.
    matches = subprocess.run(["/usr/sbin/lsof", "-nP", "-a", "-d", "cwd", "-Fp", "--", target],
                             capture_output=True, text=True, timeout=10)
    if matches.returncode not in (0, 1):
        raise RuntimeError(f"lsof exited {matches.returncode}")
    candidates = {int(line[1:]) for line in matches.stdout.splitlines() if line.startswith("p")}
    return {terminals[pid] for pid in candidates if pid in terminals}


def measure(observer, sender, mode, bundle_id, target, profile=None):
    before = snapshot(observer)
    windows_before = set(before[bundle_id]["windows"])
    terminal_windows = set(before[TERMINAL]["windows"])
    additional_terminal_windows = set()
    additional_terminal_pids = set()
    new_windows = set()
    before_ttys = set(iterm_terminals(before[ITERM]["pids"]).values()) if bundle_id == ITERM else set()
    new_ttys = set()
    subprocess.run([sender, mode], timeout=14, check=True)
    deadline = time.monotonic() + 16
    first_success = None
    while time.monotonic() < deadline:
        state = snapshot(observer)
        current_windows = set(state[bundle_id]["windows"])
        new_windows.update(current_windows - windows_before)
        additional_terminal_windows.update(set(state[TERMINAL]["windows"]) - terminal_windows)
        additional_terminal_pids.update(set(state[TERMINAL]["pids"]) - set(before[TERMINAL]["pids"]))
        if bundle_id == ITERM:
            terminals = iterm_terminals(state[ITERM]["pids"])
            current_ttys = set(terminals.values())
            new_ttys.update(current_ttys - before_ttys)
            at_target = iterm_sessions_in_folder(target, terminals)
            accepted = len(at_target) == 1
        else:
            accepted = code_received_folder(profile, target)
        if accepted:
            if first_success is None:
                first_success = time.monotonic()
            if time.monotonic() - first_success >= 4:
                break
        else:
            first_success = None
        time.sleep(0.2)
    stable = first_success is not None and time.monotonic() - first_success >= 4
    print(f"HOST-01 {bundle_id}: exact test folder confirmed={stable}, "
          f"new target layer-0 IDs seen={len(new_windows)}, still present={len(current_windows - windows_before)}, "
          f"new Apple Terminal windows={len(additional_terminal_windows)}, "
          f"new Apple Terminal processes={len(additional_terminal_pids)}", flush=True)
    if bundle_id == ITERM:
        print(f"HOST-01 iTerm: new TTYs seen={len(new_ttys)}, still active={len(current_ttys - before_ttys)}, "
              f"TTYs at requested folder={len(at_target)}, new and at requested folder={len(at_target - before_ttys)}", flush=True)
    return stable and not additional_terminal_windows and not additional_terminal_pids


def check_real_apps(observer, sender, folders):
    first, second = map(Path, folders)
    print("HOST-01: intentionally preserving only the empty probe folders used by the real apps:",
          first, second, sep="\n", flush=True)
    results = {}
    try:
        if snapshot(observer)[CODE]["pids"]:
            print("SKIP HOST-01 VS Code: already running; its private user profile will not be inspected.")
            results[CODE] = False
        else:
            cli = Path("/Applications/Visual Studio Code.app/Contents/Resources/app/bin/code")
            if not cli.is_file():
                raise RuntimeError("VS Code CLI unavailable in the standard installation")
            data = Path(tempfile.mkdtemp(prefix="dirtap-host-01-vscode-"))
            profile = data / "profile"
            print(f"HOST-01: isolated VS Code profile retained for its test window: {data}", flush=True)
            subprocess.run([cli, "--user-data-dir", profile, "--extensions-dir", data / "extensions",
                            "--disable-extensions", "--skip-welcome", "--skip-release-notes", "--new-window"],
                           check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=20)
            deadline = time.monotonic() + 20
            while not snapshot(observer)[CODE]["windows"]:
                if time.monotonic() >= deadline:
                    raise RuntimeError("isolated Code window did not become ready")
                time.sleep(0.2)
            results[CODE] = measure(observer, sender, "open-code", CODE, first, profile)
    except (OSError, RuntimeError, subprocess.SubprocessError) as error:
        print(f"HOST-01 VS Code: {error}", flush=True)
        results[CODE] = False

    try:
        results[ITERM] = measure(observer, sender, "open-iterm", ITERM, second)
    except (OSError, RuntimeError, subprocess.SubprocessError) as error:
        print(f"HOST-01 iTerm: {error}", flush=True)
        results[ITERM] = False

    if not all(results.values()):
        raise RuntimeError(f"HOST-01 incomplete or failed; results: {results}")
    print("PASS HOST-01 both real targets confirmed the requested directory; no additional Apple Terminal observed.", flush=True)
