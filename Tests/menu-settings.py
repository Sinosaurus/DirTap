"""Verify saved menu settings across independent hosts and Finder extension readers."""
from pathlib import Path
import plistlib
import shutil
import subprocess
import tempfile
import uuid


ROOT = Path(__file__).resolve().parents[1]
HOST = "host"
EXT = "extension"
SCENARIOS = {
    "CFG-01": [(HOST, "defaults"), (EXT, "defaults")],
    "CFG-02": [(HOST, "save-edits"), (HOST, "read-configured"), (EXT, "read-configured")],
    "CFG-03": [(HOST, "configure"), (HOST, "remove-disable"), (HOST, "read-disabled"), (EXT, "read-disabled")],
    "CFG-04": [(HOST, "seed-legacy"), (HOST, "read-legacy"), (EXT, "seed-legacy-empty"),
              (HOST, "read-legacy"), (EXT, "read-legacy-empty"), (HOST, "cleanup"),
              (HOST, "seed-legacy-empty"), (HOST, "read-legacy-empty")],
    "CFG-05": [(EXT, "invalid")],
    "CFG-06": [(HOST, "configure"), (EXT, "menu-en"), (HOST, "switch-zh"), (EXT, "menu-zh"),
              (HOST, "switch-system"), (HOST, "read-system"), (EXT, "read-system")],
    "CFG-07": [(HOST, "empty-domain"), (EXT, "seed-legacy"), (HOST, "read-legacy")],
    "CFG-08": [(HOST, "seed-legacy"), (HOST, "read-legacy"), (HOST, "preference-write-failure"),
              (HOST, "read-legacy"), (EXT, "read-legacy")],
    "CFG-09": [(HOST, "seed-legacy"), (HOST, "preferences-without-directory"), (EXT, "read-language-en")],
    "FND-01": [(HOST, "configure"), (EXT, "menu-en")],
    "FND-02": [(HOST, "configure"), (EXT, "menu-kinds")],
    "FND-03": [(HOST, "configure"), (EXT, "menu-tags")],
    "SEL-01": [(HOST, "configure"), (EXT, "selection-menu"), (HOST, "switch-zh"), (EXT, "selection-menu")],
    "SEL-02": [(HOST, "configure"), (EXT, "selection-exclusions"), (HOST, "remove-disable"), (EXT, "selection-disabled")],
    "SEL-03": [(HOST, "configure"), (EXT, "selection-stale")],
    "SEL-04": [(HOST, "configure"), (EXT, "selection-contexts")],
    "SEL-05": [(HOST, "configure"), (EXT, "selection-hints")],
    "SEL-06": [(HOST, "configure"), (EXT, "selection-icons")],
}


def make_probe(work, compiled, group, role):
    bundle = work / (role + ".app")
    contents = bundle / "Contents"
    binary = contents / "MacOS/Probe"
    binary.parent.mkdir(parents=True)
    shutil.copy2(compiled, binary)
    info = {"CFBundleIdentifier": group + "." + role, "CFBundleExecutable": binary.name,
            "CFBundleName": "DirTap Menu Tests", "CFBundlePackageType": "APPL",
            "CFBundleDevelopmentRegion": "en", "CFBundleLocalizations": ["en", "zh-Hans"],
            "LSUIElement": True}
    if role == EXT:
        info["NSExtension"] = {"NSExtensionPointIdentifier": "com.apple.FinderSync"}
    (contents / "Info.plist").write_bytes(plistlib.dumps(info))
    for locale in ["en.lproj", "zh-Hans.lproj"]:
        dest = contents / "Resources" / locale
        dest.mkdir(parents=True)
        shutil.copy2(ROOT / "Sources/FinderExtension" / locale / "Localizable.strings", dest)
        shutil.copy2(ROOT / "Sources/Shared" / locale / "Shared.strings", dest)
    rights = work / "group.plist"
    entitlements = {"com.apple.security.application-groups": [group]}
    if role == EXT:
        entitlements["com.apple.security.app-sandbox"] = True
    rights.write_bytes(plistlib.dumps(entitlements))
    subprocess.run(["codesign", "--force", "--sign", "-", "--entitlements", rights, bundle],
                   check=True, stdout=subprocess.DEVNULL)
    return binary


def main():
    with tempfile.TemporaryDirectory(prefix="dirtap-menu-tests-") as temporary, \
            tempfile.TemporaryDirectory(dir=Path.home() / "Library/Caches", prefix="dirtap-selection-") as folders:
        work = Path(temporary)
        compiled = work / "Probe"
        subprocess.run(["xcrun", "--sdk", "macosx", "swiftc", "-swift-version", "5",
                        *sorted((ROOT / "Sources/Shared").glob("*.swift")),
                        ROOT / "Sources/FinderExtension/FinderSync.swift", ROOT / "Tests/MenuSettingsTests.swift",
                        ROOT / "Tests/FinderSelectionTests.swift",
                        "-o", compiled], check=True)
        group = "group.local.dirtap.MenuTest." + uuid.uuid4().hex
        group_dir = Path.home() / "Library/Group Containers" / group
        if group_dir.exists():
            raise FileExistsError(group_dir)
        probes = {role: make_probe(work, compiled, group, role) for role in (HOST, EXT)}

        def invoke(role, phase):
            result = subprocess.run([probes[role], group, phase, folders], capture_output=True, text=True, timeout=15)
            if result.returncode:
                raise RuntimeError(f"{role} {phase} exited {result.returncode}: {result.stderr.strip()}")

        failed = []
        try:
            invoke(HOST, "prepare-selection")
            for case, phases in SCENARIOS.items():
                try:
                    invoke(HOST, "cleanup")
                    for role, phase in phases:
                        invoke(role, phase)
                    print("PASS", case, flush=True)
                except (RuntimeError, subprocess.TimeoutExpired) as error:
                    failed.append(case)
                    print("FAIL", case, error, flush=True)
        finally:
            try:
                for role in (HOST, EXT):
                    invoke(role, "cleanup")
            finally:
                if group_dir.is_dir():
                    shutil.rmtree(group_dir)
        if failed:
            raise SystemExit("Menu/settings failures: " + ", ".join(failed))


if __name__ == "__main__":
    main()
