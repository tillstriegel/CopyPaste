#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release
bundle="$PWD/dist/CopyPaste.app"
mkdir -p "$bundle/Contents/"{MacOS,Resources}
cp Packaging/Info.plist "$bundle/Contents/"
cp "$(swift build -c release --show-bin-path)/CopyPaste" "$bundle/Contents/MacOS/"
codesign --force --sign "${SIGN_IDENTITY:--}" "$bundle"
codesign --verify --strict "$bundle"
echo "$bundle"
