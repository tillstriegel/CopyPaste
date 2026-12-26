#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift build
if [[ $# -eq 0 ]]; then
    swiftc scripts/Receiver.swift -o .build/Receiver
fi
"$(swift build --show-bin-path)/CopyPaste" --smoke-test "$@"
