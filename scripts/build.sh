#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/sparkle.sh
sparkle_prepare
sparkle_swiftpm -c release
bundle="$PWD/dist/CopyPaste.app"
mkdir -p "$bundle/Contents/"{MacOS,Resources}
cp Packaging/Info.plist "$bundle/Contents/"
cp "$(swift build -c release --show-bin-path)/CopyPaste" "$bundle/Contents/MacOS/"
mkdir -p .build/CopyPaste.iconset
swift scripts/Icon.swift .build/CopyPaste.iconset
iconutil -c icns .build/CopyPaste.iconset -o "$bundle/Contents/Resources/CopyPaste.icns"
sparkle_embed "$bundle"
echo "$bundle"
