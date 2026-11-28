#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
installer=${1:-"$PWD/build/Install DirTap.app"}
archive="$installer/Contents/Resources/DirTap.zip"
[[ -f "$archive" ]] || { echo '请先运行 ./build.sh' >&2; exit 1; }
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
codesign --verify --deep --strict "$installer"
/usr/bin/ditto -x -k "$archive" "$scratch"
app="$scratch/DirTap.app"
codesign --verify --deep --strict "$app"
codesign -d --entitlements - --xml "$app" > "$scratch/host.plist"
codesign -d --entitlements - --xml "$app/Contents/PlugIns/FinderExtension.appex" > "$scratch/extension.plist"
xcrun --sdk macosx swiftc Sources/Shared/*.swift Sources/App/FolderAccess.swift \
    Tests/FolderRequestTests.swift -o "$scratch/test"
"$scratch/test" "$app/Contents/Info.plist" "$scratch/host.plist" "$scratch/extension.plist" "$scratch"
