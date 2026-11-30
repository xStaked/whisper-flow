#!/bin/bash
# Builds build/WhisperFlow.app and packages it as a distributable DMG.
#
#   ./scripts/make-dmg.sh
#
# The DMG is unsigned and not notarised, so first launch needs
# right-click → Open (or System Settings → Privacy & Security → Open Anyway).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

APP="$ROOT/build/WhisperFlow.app"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist" 2>/dev/null || echo "0.0.0")"
DMG="$ROOT/build/WhisperFlow-$VERSION.dmg"
STAGE="$ROOT/build/dmg-stage"

echo "==> building the app"
"$ROOT/build.sh"

echo "==> staging"
rm -rf "$STAGE"
mkdir -p "$STAGE"
cp -R "$APP" "$STAGE/WhisperFlow.app"
ln -s /Applications "$STAGE/Applications"

echo "==> creating $DMG"
# A stale mount or leftover file makes hdiutil fail with "Directory not empty".
hdiutil detach "$(basename "$DMG" .dmg)" >/dev/null 2>&1 || true
if pgrep -f "$(basename "$DMG" .dmg)" >/dev/null 2>&1; then
    echo "    (a previous DMG still looks mounted; detaching)"
    hdiutil detach -force "$ROOT/build/dmg-stage" >/dev/null 2>&1 || true
fi
rm -f "$DMG"
hdiutil create \
    -volname "WhisperFlow $VERSION" \
    -srcfolder "$STAGE" \
    -ov -format UDZO \
    "$DMG" >/dev/null

rm -rf "$STAGE"

SIZE="$(du -h "$DMG" | cut -f1)"
echo "==> done: $DMG ($SIZE)"
echo
echo "First launch of an unsigned build:"
echo "  right-click the app → Open, or System Settings → Privacy & Security → Open Anyway"
