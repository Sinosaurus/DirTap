#!/bin/bash
# Run ./build.sh before this test. All installation destinations are temporary.
set -euo pipefail
cd "$(dirname "$0")/.."
installer=${1:-"$PWD/build/Install DirTap.app"}
archive="$installer/Contents/Resources/DirTap.zip"
[[ -f "$archive" ]] || { echo '请先运行 ./build.sh' >&2; exit 1; }
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
xcrun --sdk macosx swiftc Sources/Shared/L10n.swift Sources/Shared/MenuPreferences.swift Sources/Installer/Installer.swift Tests/InstallerTests.swift -o "$scratch/test"
"$scratch/test" "$archive" "$scratch"
