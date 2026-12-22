#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift build
swiftc scripts/Receiver.swift -o .build/Receiver
"$(swift build --show-bin-path)/CopyPaste" --smoke-test
