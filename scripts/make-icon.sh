#!/bin/bash
# Regenerates Resources/AppIcon.icns from scripts/make-icon.swift.
# Usage: scripts/make-icon.sh
set -euo pipefail
cd "$(dirname "$0")/.."

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
MASTER="$WORK/icon-1024.png"
ICONSET="$WORK/AppIcon.iconset"

swift scripts/make-icon.swift "$MASTER"
mkdir -p "$ICONSET"
for s in 16 32 128 256 512; do
  sips -z "$s" "$s" "$MASTER" --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
  d=$((s * 2))
  sips -z "$d" "$d" "$MASTER" --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o Resources/AppIcon.icns
cp "$MASTER" Resources/AppIcon-1024.png
echo "Wrote Resources/AppIcon.icns (preview: Resources/AppIcon-1024.png)"
