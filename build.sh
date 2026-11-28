#!/bin/bash
set -euo pipefail

if [[ $# -gt 1 || ( $# -eq 1 && ${1:-} != --test-terminal && ${1:-} != --full ) ]]; then
    echo "用法：$0 [--test-terminal | --full]" >&2
    exit 2
fi
cd "$(dirname "$0")"
mkdir -p build
stage=$(mktemp -d "$PWD/build/.dirtap-build.XXXXXX")
trap 'rm -rf "$stage"' EXIT
app="$stage/DirTap.app"
extension="$app/Contents/PlugIns/FinderExtension.appex"
installer="$stage/Install DirTap.app"
archive="$installer/Contents/Resources/DirTap.zip"
identity="${SIGN_IDENTITY:--}"
target="$(uname -m)-apple-macosx15.0"

mkdir -p "$app/Contents/MacOS" "$extension/Contents/MacOS"
for bundle in "$app" "$extension" "$installer"; do
    mkdir -p "$bundle/Contents/Resources"
    cp Assets/AppIcon.icns "$bundle/Contents/Resources/AppIcon.icns"
done
copy_localizations() {
    local bundle="$1" target="$2" language resources
    for language in en zh-Hans; do
        resources="$bundle/Contents/Resources/$language.lproj"
        mkdir -p "$resources"
        cp "Sources/$target/$language.lproj/Localizable.strings" \
           "Sources/$target/$language.lproj/InfoPlist.strings" \
           "Sources/Shared/$language.lproj/Shared.strings" "$resources/"
        if [[ "$target" == App ]]; then
            cp "Sources/App/$language.lproj/Privacy.html" \
               "Sources/App/$language.lproj/Support.html" "$resources/"
        fi
    done
}
copy_localizations "$app" App
copy_localizations "$extension" FinderExtension
copy_localizations "$installer" Installer
cp Sources/App/PrivacyInfo.xcprivacy "$app/Contents/Resources/"
cp Sources/FinderExtension/PrivacyInfo.xcprivacy "$extension/Contents/Resources/"
cp Packaging/App-Info.plist "$app/Contents/Info.plist"
cp Packaging/FinderExtension-Info.plist "$extension/Contents/Info.plist"

xcrun --sdk macosx swiftc -swift-version 5 -O -target "$target" \
    -application-extension -parse-as-library -module-name TerminalHereFinder \
    -Xlinker -e -Xlinker _NSExtensionMain -framework FinderSync \
    Sources/Shared/*.swift Sources/FinderExtension/FinderSync.swift \
    -o "$extension/Contents/MacOS/FinderExtension"
xcrun --sdk macosx swiftc -swift-version 5 -O -target "$target" \
    Sources/Shared/*.swift Sources/App/*.swift -o "$app/Contents/MacOS/DirTap"

codesign --force --sign "$identity" --entitlements Packaging/FinderExtension.entitlements "$extension"
codesign --force --sign "$identity" --entitlements Packaging/App.entitlements "$app"
codesign --verify --deep --strict "$app"

mkdir -p "$installer/Contents/MacOS" "$installer/Contents/Resources"
cp Packaging/Installer-Info.plist "$installer/Contents/Info.plist"
xcrun --sdk macosx swiftc -swift-version 5 -O -target "$target" \
    Sources/Shared/L10n.swift Sources/Shared/MenuPreferences.swift Sources/Installer/*.swift -o "$installer/Contents/MacOS/DirTapInstaller"

# Finder should discover the extension only after its host is unpacked.
/usr/bin/ditto -c -k --keepParent "$app" "$archive"
codesign --force --sign "$identity" "$installer"
codesign --verify --deep --strict "$installer"
if [[ ${1:-} == --full ]]; then
    args=(--live --installer "$installer")
    if [[ -n ${DIRTAP_TEST_RESULTS_DIR:-} ]]; then args+=(--output "$DIRTAP_TEST_RESULTS_DIR"); fi
    python3 -B Tests/verify.py "${args[@]}"
else
    ./Tests/run-all.sh "$installer"
    if [[ ${1:-} == --test-terminal ]]; then
        python3 Tests/terminal-integration.py
    fi
fi

# Keep the last tested bundles available while building. Swapping each complete
# directory on the same volume also protects readers during concurrent builds.
python3 - "$stage" <<'PY'
import ctypes
import fcntl
import os
from pathlib import Path
import sys

stage = Path(sys.argv[1])
destination = stage.parent
rename_swap = ctypes.CDLL(None, use_errno=True).renamex_np

def publish(source, target):
    if target.exists():
        if rename_swap(os.fsencode(source), os.fsencode(target), 2) != 0:  # RENAME_SWAP
            code = ctypes.get_errno()
            raise OSError(code, os.strerror(code), str(target))
    else:
        source.rename(target)

lock = os.open(destination, os.O_RDONLY)
try:
    fcntl.flock(lock, fcntl.LOCK_EX)
    app = "DirTap.app"
    publish(stage / app, destination / app)
    try:
        publish(stage / "Install DirTap.app", destination / "Install DirTap.app")
    except OSError:
        publish(destination / app, stage / app)
        raise
finally:
    os.close(lock)
PY
printf '已通过本次构建的测试：%s/build/DirTap.app\n' "$PWD"
printf '双击安装器：%s/build/Install DirTap.app\n' "$PWD"
