#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
APP=build/AetherOverlay.app
CONFIG=${CONFIG:-release}   # debug | release
swift build -c "$CONFIG"
BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path)"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/AetherOverlay" "$APP/Contents/MacOS/AetherOverlay"
cp Resources/Info.plist "$APP/Contents/Info.plist"
# Copy SwiftPM resource bundles (e.g. KeyboardShortcuts) into Contents/Resources
for b in "$BIN_DIR"/*.bundle; do
  [ -e "$b" ] || continue
  cp -R "$b" "$APP/Contents/Resources/"
done
codesign --force --deep --sign - "$APP"
codesign --verify --verbose "$APP"
echo "Built $APP"
