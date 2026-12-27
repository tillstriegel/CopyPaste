#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift build
app="$(swift build --show-bin-path)/CopyPaste"
# Run the save checks before macOS starts processing the media previews.
if [[ $# -eq 0 ]]; then
    set -- core previews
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
