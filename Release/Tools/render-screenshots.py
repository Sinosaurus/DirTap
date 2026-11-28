#!/usr/bin/env python3
"""From the project root: ./build.sh && python3 Release/Tools/render-screenshots.py

Requires macOS with a logged-in desktop session and Swift command-line tools.
App Store Connect accepts 1440 × 900 for Mac. Capture the actual settings window
offscreen, using bundled translations and icon assets from the specified build.
https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications/
"""

import argparse
from pathlib import Path
import plistlib
import shutil
import struct
import subprocess
import tempfile
import uuid


def render(app, output, check_compact=False):
    project = Path(__file__).resolve().parents[2]
    group = f"group.local.mactools.DirTapCapture.{uuid.uuid4().hex}"
    with tempfile.TemporaryDirectory(prefix="dirtap-capture-") as temporary:
        work = Path(temporary)
        bundle = work / "Capture.app"
        contents = bundle / "Contents"
        binary = contents / "MacOS" / "Capture"
        binary.parent.mkdir(parents=True)
        shutil.copytree(app / "Contents" / "Resources", contents / "Resources")
        (contents / "Info.plist").write_bytes(plistlib.dumps({
            "CFBundleIdentifier": group + ".host",
            "CFBundleExecutable": binary.name,
            "CFBundleName": "Capture",
            "CFBundlePackageType": "APPL",
            "CFBundleDevelopmentRegion": "en",
        }))
        entitlements = work / "Capture.entitlements"
        entitlements.write_bytes(plistlib.dumps({"com.apple.security.application-groups": [group]}))
        subprocess.run([
            "xcrun", "--sdk", "macosx", "swiftc", "-swift-version", "5",
            *sorted((project / "Sources/Shared").glob("*.swift")),
            project / "Sources/App/FolderAccess.swift",
            project / "Sources/App/SettingsWindow.swift",
            Path(__file__).with_name("CaptureSettings.swift"), "-o", binary,
        ], check=True)
        subprocess.run(["codesign", "--force", "--sign", "-", "--entitlements", entitlements, bundle], check=True)
        group_container = Path.home() / "Library" / "Group Containers" / group
        if group_container.exists():
            raise FileExistsError(group_container)
        try:
            flags = ["--check-compact"] if check_compact else []
            subprocess.run([binary, group, work, *flags], timeout=45, check=True)
        finally:
            if group_container.is_dir():
                shutil.rmtree(group_container)
        for language in ("zh-Hans", "en"):
            source = work / (language + ".png")
            header = source.read_bytes()[:29]
            # PNG IHDR: width, height, bits per channel and color type (2 = RGB).
            if header[:8] != b"\x89PNG\r\n\x1a\n" or struct.unpack(">IIBB", header[16:26]) != (1440, 900, 8, 2):
                raise ValueError(f"Unexpected screenshot format: {source}")
            target = output / language / "01-settings.png"
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(source, target)
            print(target)
            if check_compact:
                for edge in ("top", "bottom"):
                    shutil.copyfile(work / f"{language}-{edge}.png", target.parent / f"compact-{edge}.png")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--app", type=Path, default=Path("build/DirTap.app"))
    parser.add_argument("--output", type=Path, default=Path("Release/Screenshots"))
    parser.add_argument("--check-compact", action="store_true",
                        help="also check scrolling at the minimum window size and capture both ends")
    args = parser.parse_args()
    render(args.app.resolve(), args.output.resolve(), args.check_compact)
