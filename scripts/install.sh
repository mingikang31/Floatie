#!/bin/bash
# Builds a release bundle and installs it into /Applications, replacing any previous copy.
#
#   scripts/install.sh               # build, install, relaunch
#   scripts/install.sh --no-open     # build and install only
#   DEST_DIR=~/Applications scripts/install.sh   # install somewhere else
#
# Settings, providers, logins and hotkeys live in UserDefaults / Application Support / WebKit data
# stores (keyed by the bundle identifier), so they survive a reinstall.
set -euo pipefail
cd "$(dirname "$0")/.."

OPEN_AFTER=1
for arg in "$@"; do
  case "$arg" in
    --no-open) OPEN_AFTER=0 ;;
    -h|--help) sed -n '2,10p' "$0"; exit 0 ;;
    *) echo "Unknown option: $arg" >&2; exit 2 ;;
  esac
done

PLIST=Resources/Info.plist
APP_NAME="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleName' "$PLIST")"
EXEC="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$PLIST")"
DEST_DIR="${DEST_DIR:-/Applications}"
DEST="$DEST_DIR/$APP_NAME.app"

CONFIG=release scripts/bundle.sh

# Quit a running copy (from /Applications or build/) so the bundle can be replaced.
if pgrep -x "$EXEC" >/dev/null; then
  echo "Quitting running ${APP_NAME}…"
  pkill -TERM -x "$EXEC" || true
  for _ in $(seq 1 50); do pgrep -x "$EXEC" >/dev/null || break; sleep 0.1; done
  if pgrep -x "$EXEC" >/dev/null; then pkill -KILL -x "$EXEC" || true; sleep 0.3; fi
fi

mkdir -p "$DEST_DIR"
rm -rf "$DEST"
ditto "build/$APP_NAME.app" "$DEST"
# Refresh Launch Services so Finder / Spotlight / the Dock pick up the new icon and version.
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
[ -x "$LSREGISTER" ] && "$LSREGISTER" -f "$DEST" >/dev/null 2>&1 || true
touch "$DEST"
codesign --verify "$DEST"
echo "Installed $DEST"

if [ "$OPEN_AFTER" -eq 1 ]; then
  open "$DEST"
  echo "Launched $APP_NAME"
fi
