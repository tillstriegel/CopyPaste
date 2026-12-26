#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift build
app="$(swift build --show-bin-path)/CopyPaste"
# Give macOS a chance to release temporary preview files before testing saves.
if [[ $# -eq 0 ]]; then
    set -- previews core
fi
result=0
for group in "$@"; do
    if [[ "$group" == core ]]; then
        swiftc scripts/Receiver.swift -o .build/Receiver
    fi
    echo "Checking $group"
    "$app" --smoke-test "$group" || result=1
done
exit "$result"
