#!/bin/bash
# Builds the SwiftPM executable and wraps it into build/<AppName>.app.
#
#   scripts/bundle.sh                  # release build (default)
#   CONFIG=debug scripts/bundle.sh     # debug build
#   SIGN_IDENTITY="Apple Development: …" scripts/bundle.sh   # sign with a real identity (default: ad hoc)
#
# App name, executable name and icon are read from Resources/Info.plist, so renaming the app only
# needs Info.plist plus the SwiftPM product/target name (which must equal CFBundleExecutable).
set -euo pipefail
cd "$(dirname "$0")/.."

PLIST=Resources/Info.plist
plist_get() { /usr/libexec/PlistBuddy -c "Print :$1" "$PLIST" 2>/dev/null || true; }
APP_NAME="$(plist_get CFBundleName)"
EXEC="$(plist_get CFBundleExecutable)"
ICON="$(plist_get CFBundleIconFile)"
[ -n "$APP_NAME" ] && [ -n "$EXEC" ] || { echo "CFBundleName / CFBundleExecutable missing in $PLIST" >&2; exit 1; }

APP="build/$APP_NAME.app"
CONFIG=${CONFIG:-release}   # debug | release
SIGN_IDENTITY=${SIGN_IDENTITY:--}

swift build -c "$CONFIG" --product "$EXEC"
BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path)"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/$EXEC" "$APP/Contents/MacOS/$EXEC"
cp "$PLIST" "$APP/Contents/Info.plist"
if [ -n "$ICON" ]; then
  [ -f "Resources/$ICON.icns" ] || { echo "Missing Resources/$ICON.icns (run scripts/make-icon.sh)" >&2; exit 1; }
  cp "Resources/$ICON.icns" "$APP/Contents/Resources/$ICON.icns"
fi
# Copy SwiftPM resource bundles (e.g. KeyboardShortcuts) into Contents/Resources
for b in "$BIN_DIR"/*.bundle; do
  [ -e "$b" ] || continue
  cp -R "$b" "$APP/Contents/Resources/"
done

codesign --force --deep --sign "$SIGN_IDENTITY" "$APP"
codesign --verify --verbose "$APP"
echo "Built $APP"
