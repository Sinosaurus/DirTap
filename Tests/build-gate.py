"""Exercise build.sh's publication gate in a private workspace with controlled test outcomes."""
from pathlib import Path
import os
import plistlib
import shutil
import subprocess
import tempfile
from zipfile import ZipFile


ROOT = Path(__file__).resolve().parents[1]
BUNDLES = ("DirTap.app", "Install DirTap.app")


def main():
    with tempfile.TemporaryDirectory(prefix="dirtap-gate-") as scratch:
        work = Path(scratch)
        shutil.copy2(ROOT / "build.sh", work)
        for name in ("Sources", "Packaging", "Assets"):
            (work / name).symlink_to(ROOT / name, target_is_directory=True)
        tests = work / "Tests"
        tests.mkdir()
        offline = tests / "run-all.sh"
        offline.write_text("""#!/bin/bash
set -eu
test -f "$1/Contents/Resources/DirTap.zip"
echo offline >> "$RUN_LOG"
exit "$OFFLINE_RESULT"
""")
        offline.chmod(0o755)
        (tests / "verify.py").write_text(
            "import os, sys\n"
            "from pathlib import Path\n"
            "assert '--live' in sys.argv\n"
            "candidate = Path(sys.argv[sys.argv.index('--installer') + 1])\n"
            "assert candidate.parent.name.startswith('.dirtap-build.')\n"
            "assert (candidate / 'Contents/Resources/DirTap.zip').is_file()\n"
            "with open(os.environ['RUN_LOG'], 'a') as log: print('full', file=log)\n"
            "sys.exit(int(os.environ['LIVE_RESULT']))\n"
        )
        (tests / "terminal-integration.py").write_text(
            "import os, sys\n"
            "with open(os.environ['RUN_LOG'], 'a') as log:\n"
            "    print('live', file=log)\n"
            "sys.exit(int(os.environ['LIVE_RESULT']))\n"
        )
        output = work / "build"
        for name in BUNDLES:
            old = output / name
            old.mkdir(parents=True)
            (old / "previous").write_text(name)
        previous = {name: (output / name).stat().st_ino for name in BUNDLES}
        log = work / "ran.txt"
        for case, flags, first, second, expected in [
            ("full candidate regression failure", ["--full"], 0, 65, ["full"]),
            ("offline failure", ["--test-terminal"], 73, 0, ["offline"]),
            ("live failure", ["--test-terminal"], 0, 71, ["offline", "live"]),
            ("all checks pass", ["--test-terminal"], 0, 0, ["offline", "live"]),
            ("full candidate regression success", ["--full"], 0, 0, ["full"]),
        ]:
            log.write_text("")
            env = dict(os.environ, SIGN_IDENTITY="-", RUN_LOG=str(log),
                       OFFLINE_RESULT=str(first), LIVE_RESULT=str(second))
            result = subprocess.run([work / "build.sh", *flags], cwd=work, env=env,
                                    capture_output=True, text=True, timeout=150)
            assert result.returncode == (first or second), (case, result.returncode, result.stderr)
            assert log.read_text().splitlines() == expected, case
            assert not list(output.glob(".dirtap-build.*")), case
            if result.returncode:
                for name in BUNDLES:
                    assert (output / name).stat().st_ino == previous[name], (case, name)
                    assert (output / name / "previous").read_text() == name, (case, name)
            else:
                for name in BUNDLES:
                    subprocess.run(["codesign", "--verify", "--deep", "--strict", output / name], check=True)
                with ZipFile(output / BUNDLES[1] / "Contents/Resources/DirTap.zip") as archive:
                    host = (output / BUNDLES[0] / "Contents/Info.plist").read_bytes()
                    assert plistlib.loads(archive.read("DirTap.app/Contents/Info.plist")) == plistlib.loads(host)
            print("PASS", case, flush=True)


if __name__ == "__main__":
    main()
