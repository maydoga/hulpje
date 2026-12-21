#!/bin/bash
# Tests the window tiling against a real window on both displays. Needs two displays and
# a terminal with Accessibility permission. Exit 0: every window landed where it should.
set -euo pipefail
cd "$(dirname "$0")/../.."
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
swiftc -O scripts/test-windows/window/main.swift -o "$TMP/window" &
A=$!
swiftc -O Sources/Hulpje/Windows/WindowManager.swift Sources/Hulpje/Core/Accessibility.swift \
    scripts/test-windows/runner/main.swift -o "$TMP/runner"
wait $A
PIDS=()
for g in A B C D E F G H I; do "$TMP/runner" "$TMP/window" $g > "$TMP/$g.txt" 2> "$TMP/$g.log" & PIDS+=($!); done
FAIL=0
for p in "${PIDS[@]}"; do wait "$p" || FAIL=1; done
cat "$TMP"/?.txt | grep -E '^(GOED|FOUT|OVERGESLAGEN|geen)' || FAIL=1
exit $FAIL
