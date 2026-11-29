"""Exercise SwiftUI settings controls inside a disposable app, without cross-process AX access."""
import argparse
from pathlib import Path
import plistlib
import shutil
import subprocess
import tempfile
import uuid


ROOT = Path(__file__).resolve().parents[1]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    cases = ("UI-03", "UI-04", "UI-05", "UI-07")
    parser.add_argument("--case", choices=cases)
    parser.add_argument("--language", choices=("en", "zh-Hans"))
    args = parser.parse_args()
    group = "group.local.dirtap.SettingsTest." + uuid.uuid4().hex
    group_dir = Path.home() / "Library/Group Containers" / group
    if group_dir.exists():
        raise FileExistsError(group_dir)
    with tempfile.TemporaryDirectory(prefix="dirtap-settings-test-") as tmp:
        work = Path(tmp)
        app = work / "SettingsProbe.app"
        contents = app / "Contents"
        binary = contents / "MacOS/Probe"
        binary.parent.mkdir(parents=True)
        (contents / "Info.plist").write_bytes(plistlib.dumps({
            "CFBundleIdentifier": group + ".host", "CFBundleExecutable": binary.name,
            "CFBundlePackageType": "APPL", "CFBundleDevelopmentRegion": "en",
            "CFBundleLocalizations": ["en", "zh-Hans"], "LSUIElement": True,
        }))
        for locale in ("en.lproj", "zh-Hans.lproj"):
            dest = contents / "Resources" / locale
            dest.mkdir(parents=True)
            for module, name in (("App", "Localizable.strings"), ("Shared", "Shared.strings")):
                shutil.copy2(ROOT / "Sources" / module / locale / name, dest)
        subprocess.run(["xcrun", "--sdk", "macosx", "swiftc", "-swift-version", "5",
                        *sorted((ROOT / "Sources/Shared").glob("*.swift")),
                        ROOT / "Sources/App/SettingsWindow.swift", ROOT / "Sources/App/FolderAccess.swift",
                        Path(__file__).with_suffix(".swift"), "-o", binary], check=True)
        rights = work / "entitlements.plist"
        rights.write_bytes(plistlib.dumps({"com.apple.security.application-groups": [group]}))
        subprocess.run(["codesign", "--force", "--sign", "-", "--entitlements", rights, app], check=True)
        failed = []
        try:
            with tempfile.TemporaryDirectory(dir=Path.home() / "Library/Caches", prefix="dirtap-setup-") as folder:
                for case in ([args.case] if args.case else cases):
                    for language in ([args.language] if args.language else ("en", "zh-Hans")):
                        phases = ("setup-cancel", "setup-skip", "setup-reopen", "setup-allow",
                                  "setup-authorized", "setup-upgrade") if case == "UI-07" else (case,)
                        try:
                            for phase in phases:
                                subprocess.run([binary, phase, language, group, folder], check=True, timeout=20)
                            print("PASS", case, language, flush=True)
                        except (subprocess.CalledProcessError, subprocess.TimeoutExpired) as error:
                            failed.append(case + "/" + language)
                            print("FAIL", case, language, phase, error, flush=True)
        finally:
            subprocess.run([binary, "cleanup", "en", group], check=True, timeout=10)
            if group_dir.exists():
                shutil.rmtree(group_dir)
        if failed:
            raise SystemExit("Failed settings UI cases: " + ", ".join(failed))


if __name__ == "__main__":
    main()
