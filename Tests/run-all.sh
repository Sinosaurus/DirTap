#!/bin/bash
# Run every offline suite even if another one fails. A failed suite blocks packaging.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
installer=${1:-"$PWD/build/Install DirTap.app"}
result=0

run_suite() {
    local name=$1 code
    shift
    printf '\n== %s ==\n' "$name"
    if "$@"; then
        printf 'PASS suite %s\n' "$name"
    else
        code=$?
        printf 'FAIL suite %s (exit %s)\n' "$name" "$code" >&2
        if (( result == 0 )); then result=$code; fi
    fi
}

run_suite terminal ./Tests/terminal-open.sh
run_suite terminal-observer python3 -B Tests/terminal-observer.py
run_suite requests ./Tests/folder-request.sh "$installer"
run_suite host-requests python3 Tests/host-requests.py
run_suite menu-settings python3 Tests/menu-settings.py
run_suite folder-access python3 Tests/folder-access.py
run_suite installer ./Tests/installer.sh "$installer"
run_suite package python3 -B Tests/localizations.py "$installer"
exit "$result"
