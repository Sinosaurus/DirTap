"""Exercise DirTap's real bookmark and folder handoff code in disposable macOS bundles."""
import argparse
import json
from pathlib import Path
import plistlib
import shutil
import subprocess
import tempfile
import time
import uuid


ROOT = Path(__file__).resolve().parents[1]
LSREGISTER = Path("/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister")


def bundle(work, binary, identifier, receiver=False):
    app = work / ("Probe.app/Contents/Helpers/Receiver.app" if receiver else "Probe.app")
    contents = app / "Contents"
    (contents / "MacOS").mkdir(parents=True)
    shutil.copy2(binary, contents / "MacOS/Probe")
    info = {"CFBundleIdentifier": identifier, "CFBundleExecutable": "Probe", "CFBundlePackageType": "APPL",
            "CFBundleVersion": "1", "LSUIElement": True}
    options = []
    if receiver:
        info["QAOutputDirectory"] = str(work)
        # No change to the default application used to open the user's folders.
        info["CFBundleDocumentTypes"] = [{"CFBundleTypeRole": "Viewer", "LSHandlerRank": "None",
                                          "LSItemContentTypes": ["public.folder"]}]
    else:
        rights = work / "sandbox.plist"
        rights.write_bytes(plistlib.dumps({"com.apple.security.app-sandbox": True,
                                           "com.apple.security.files.user-selected.read-only": True,
                                           "com.apple.security.files.bookmarks.app-scope": True}))
        options = ["--entitlements", rights]
    (contents / "Info.plist").write_bytes(plistlib.dumps(info))
    subprocess.run(["codesign", "--force", "--sign", "-", *options, app], check=True)
    return app


def check_handoff(work, app, identifier, sender, expected):
    receiver_id = identifier + ".receiver"
    receipt = work / "received.jsonl"
    receipt.touch()
    subprocess.run([LSREGISTER, "-f", app], check=True)
    try:
        subprocess.run(["/usr/bin/open", "-gj", "-a", app], check=True, timeout=10)
        deadline = time.monotonic() + 5
        while not (work / "receiver.ready").exists():
            if time.monotonic() >= deadline:
                raise RuntimeError("ACC-05: temporary receiver did not start")
            time.sleep(0.05)
        for count, mode in enumerate(["open-first", "open-second"], start=1):
            subprocess.run([sender, mode, receiver_id], check=True, timeout=12)
            deadline = time.monotonic() + 8
            while len(receipt.read_text().splitlines()) < count and time.monotonic() < deadline:
                time.sleep(0.05)
        received = [path for line in receipt.read_text().splitlines() for path in json.loads(line)]
        if received != expected:
            raise AssertionError("ACC-05: fixture receiver did not receive exactly the two requested folders in order")
        print("PASS ACC-05 host delivered both granted folders once to the fixture via NSWorkspace", flush=True)
    finally:
        subprocess.run([LSREGISTER, "-u", app], check=True)


def run(with_receiver, real_apps=False):
    identifier = "local.dirtap.qa.FolderAccess." + uuid.uuid4().hex
    # Launch Services omits apps under the user's system temp directory when
    # resolving them by bundle identifier, even if they are running.
    with tempfile.TemporaryDirectory(dir="/Users/Shared" if with_receiver else None,
                                     prefix="dirtap-folder-access-") as tmp:
        work = Path(tmp)
        binary = work / "fixture"
        subprocess.run(["xcrun", "--sdk", "macosx", "swiftc", *sorted((ROOT / "Sources/Shared").glob("*.swift")),
                        ROOT / "Sources/App/FolderAccess.swift", ROOT / "Tests/FolderAccessProbe.swift",
                        "-o", binary], check=True)
        # An App Sandbox process can discover a helper inside its own signed
        # bundle without adding an exception for the temporary build directory.
        receiver = bundle(work, binary, identifier + ".receiver", receiver=True) if with_receiver else None
        sender = bundle(work, binary, identifier) / "Contents/MacOS/Probe"
        try:
            expected = json.loads(subprocess.check_output([sender, "prepare"], text=True, timeout=15))
            subprocess.run([sender, "verify"], check=True, timeout=15)
            if with_receiver:
                check_handoff(work, receiver, identifier, sender, expected)
            if real_apps:
                from folder_access_apps import check_real_apps
                check_real_apps(binary, sender, expected)
            for mode in ["forget", "forgotten"]:
                subprocess.run([sender, mode], check=True, timeout=15)
        finally:
            cleanup = "preserve-open-folders" if real_apps else "cleanup"
            subprocess.run([sender, cleanup], check=True, timeout=15)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--with-receiver", action="store_true", help="exercise Launch Services with a temporary, windowless receiver")
    parser.add_argument("--real-apps", action="store_true",
                        help="HOST-01: open real iTerm and VS Code windows in empty test folders; keep these windows and their data")
    args = parser.parse_args()
    run(args.with_receiver, args.real_apps)
