"""PKG-05. Build a temporary unsigned Mac App Store archive and check its actual products."""
import os
from pathlib import Path
import subprocess
import tempfile

from localizations import ROOT, read_table, release_versions, verify


def main():
    env = os.environ.copy()
    if "DEVELOPER_DIR" not in env:
        active = Path(subprocess.check_output(["xcode-select", "-p"], text=True).strip())
        standard = Path("/Applications/Xcode.app/Contents/Developer")
        if not (active / "usr/bin/xcodebuild").is_file() and standard.is_dir():
            env["DEVELOPER_DIR"] = str(standard)
    with tempfile.TemporaryDirectory(prefix="dirtap-store-test-") as temp:
        work = Path(temp)
        archive = work / "DirTap.xcarchive"
        subprocess.run([
            "xcodebuild", "-quiet", "-project", ROOT / "DirTap.xcodeproj", "-scheme", "DirTap",
            "-configuration", "Release", "-destination", "generic/platform=macOS",
            "-derivedDataPath", work / "DerivedData", "-archivePath", archive,
            "ONLY_ACTIVE_ARCH=NO", "ARCHS=arm64 x86_64", "CODE_SIGNING_ALLOWED=NO", "archive",
        ], env=env, check=True)
        products = archive / "Products/Applications"
        host = products / "DirTap.app"
        assert list(products.glob("*.app")) == [host], "Store archive should contain only DirTap.app"
        extension = host / "Contents/PlugIns/FinderExtension.appex"
        assert list((host / "Contents/PlugIns").glob("*.appex")) == [extension], "Expected one Finder extension"
        host_id = read_table(host / "Contents/Info.plist")["CFBundleIdentifier"]
        versions = release_versions()
        for bundle, target in [(host, "App"), (extension, "FinderExtension")]:
            verify(bundle, target, versions)
            info = read_table(bundle / "Contents/Info.plist")
            if target == "FinderExtension":
                assert info["CFBundleIdentifier"] == host_id + ".FinderExtension"
            binary = bundle / "Contents/MacOS" / info["CFBundleExecutable"]
            archs = subprocess.check_output(["lipo", "-archs", binary], text=True).split()
            assert set(archs) == {"arm64", "x86_64"}, (target, archs)
            print("PASS PKG-05 ·", bundle.name, info["CFBundleVersion"], *archs)


if __name__ == "__main__":
    main()
