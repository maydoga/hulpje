#!/bin/bash
# Tests text replacement with real, marked key events that are caught before any app. Needs
# a terminal with Accessibility. Exit 0: all good. Give a folder to get pictures as well,
# RONDES=6 to repeat. Not next to a heavy build: macOS switches slow listeners off.
set -euo pipefail
cd "$(dirname "$0")/../.."
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
swiftc -Onone Sources/Hulpje/Replacements/Replacement{,Engine,Store,sView}.swift \
    Sources/Hulpje/Core/Accessibility.swift scripts/test-replacements/main.swift -o "$TMP/test"
PICTURES=
if [ $# -gt 0 ]; then "$TMP/test" "$1" & PICTURES=$!; fi
STATUS=0
for _ in $(seq "${RONDES:-1}"); do "$TMP/test" || STATUS=$?; done
if [ -n "$PICTURES" ]; then wait "$PICTURES" || STATUS=1; fi
exit $STATUS
