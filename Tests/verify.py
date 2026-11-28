"""Run DirTap regression checks, preserve per-suite logs and report skipped live states."""
import argparse
from datetime import datetime
import json
from pathlib import Path
import subprocess
import sys


ROOT = Path(__file__).resolve().parents[1]
PYTHON = sys.executable


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--live", action="store_true",
                        help="use a logged-in Mac to verify real Terminal windows and the folder receiver")
    parser.add_argument("--real-apps", action="store_true",
                        help="with --live, also open empty folders in installed VS Code and iTerm")
    parser.add_argument("--output", type=Path, help="empty results directory (default: timestamped under build)")
    parser.add_argument("--installer", type=Path, default=ROOT / "build/Install DirTap.app",
                        help="candidate installer next to the matching DirTap.app")
    args = parser.parse_args()
    if args.real_apps and not args.live:
        parser.error("--real-apps requires --live")
    output = (args.output or ROOT / "build" / ("QA-" + datetime.now().strftime("%Y%m%d-%H%M%S"))).resolve()
    output.mkdir(parents=True, exist_ok=True)
    if any(output.iterdir()):
        parser.error(f"Choose an empty results directory to preserve earlier evidence: {output}")

    results = {}

    def check(name, command, timeout=300):
        log = output / (name + ".log")
        print(f"Running {name} → {log}", flush=True)
        with log.open("w") as stream:
            try:
                status = subprocess.run(command, cwd=ROOT, stdout=stream, stderr=subprocess.STDOUT,
                                        timeout=timeout).returncode
            except (OSError, subprocess.TimeoutExpired) as error:
                print(error, file=stream)
                status = 1
        results[name] = "PASS" if status == 0 else "FAIL"
        print(results[name], name, flush=True)
        return status == 0

    installer = args.installer.resolve()
    check("offline", [ROOT / "Tests/run-all.sh", installer])
    check("build-gate", [PYTHON, "Tests/build-gate.py"])
    check("store-archive", [PYTHON, "-B", "Tests/package-store.py"])
    if args.live:
        check("settings-window", [PYTHON, "Release/Tools/render-screenshots.py", "--check-compact",
                                  "--app", installer.parent / "DirTap.app", "--output", output / "screenshots"])
        check("settings-actions", [PYTHON, "Tests/settings-actions.py"])
        check("folder-receiver", [PYTHON, "Tests/folder-access.py", "--with-receiver"])
        if args.real_apps:
            check("third-party-apps", [PYTHON, "-B", "Tests/folder-access.py", "--real-apps"])
        else:
            results["third-party-apps"] = "SKIP: add --real-apps to open installed VS Code and iTerm"
        desktop = output / "desktop-counts.json"
        terminal = [PYTHON, "Tests/terminal-integration.py"]
        if check("terminal-desktop", [*terminal, "--result", desktop]):
            if json.loads(desktop.read_text())["terminal_was_running"]:
                results["terminal-desktop-cold"] = "SKIP: Terminal was already running"
            else:
                check("terminal-desktop-warm", [*terminal, "--result", output / "warm-counts.json"])
        check("terminal-project", [*terminal, "--selected", ROOT / "Tests", "--result", output / "project-counts.json"])
    else:
        results["live"] = "SKIP: run with --live in a logged-in macOS session"
    (output / "results.json").write_text(json.dumps(results, ensure_ascii=False, indent=2) + "\n")
    for name, status in results.items():
        print(f"{name}: {status}")
    return int("FAIL" in results.values())


if __name__ == "__main__":
    sys.exit(main())
