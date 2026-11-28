"""Exercise real host request handling with process-local picker/launcher doubles."""
from pathlib import Path
import plistlib
import shutil
import subprocess
import tempfile
import uuid


ROOT = Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory(prefix="dirtap-host-probe-") as temporary:
    contents = Path(temporary) / "HostProbe.app/Contents"
    binary = contents / "MacOS/HostProbe"
    binary.parent.mkdir(parents=True)
    (contents / "Info.plist").write_bytes(plistlib.dumps({
        "CFBundleIdentifier": "local.dirtap.HostTest." + uuid.uuid4().hex,
        "CFBundleExecutable": binary.name, "CFBundlePackageType": "APPL",
        "CFBundleDevelopmentRegion": "en", "LSUIElement": True,
    }))
    dest = contents / "Resources/en.lproj"
    dest.mkdir(parents=True)
    for module, table in (("App", "Localizable.strings"), ("Shared", "Shared.strings")):
        shutil.copy2(ROOT / "Sources" / module / "en.lproj" / table, dest)
    subprocess.run([
        "xcrun", "--sdk", "macosx", "swiftc", "-swift-version", "5",
        *sorted((ROOT / "Sources/Shared").glob("*.swift")), ROOT / "Sources/App/AppDelegate.swift",
        ROOT / "Sources/App/FolderAccess.swift", Path(__file__).with_suffix(".swift"), "-o", binary,
    ], check=True)
    # The real public URL route accepts paths inside the user's home. Create
    # only fresh fixture directories there; neither installed app nor real UI is invoked.
    with tempfile.TemporaryDirectory(dir=Path.home() / "Library/Caches", prefix="dirtap-host-test-") as root:
        for name in ("first", "next"):
            (Path(root) / name).mkdir()
        failed = []
        for case in ("HOST-02", "ROUTE-02", "HOST-03"):
            result = subprocess.run([binary, case, root], capture_output=True, text=True, timeout=15)
            if result.returncode:
                failed.append(case)
                print("FAIL", case, result.stderr.strip(), flush=True)
            else:
                print("PASS", case, flush=True)
        if failed:
            raise SystemExit("Host request failures: " + ", ".join(failed))
