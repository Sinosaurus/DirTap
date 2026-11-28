#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
xcrun --sdk macosx swiftc Sources/Shared/*.swift Sources/FinderExtension/FinderSync.swift Tests/TerminalOpenTests.swift -o "$scratch/test"
"$scratch/test"
