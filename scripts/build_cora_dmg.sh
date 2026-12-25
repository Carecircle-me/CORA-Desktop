#!/bin/sh
# Build dist/CORA-Desktop.dmg from app/build/CORA Desktop.app.
# Run `make app` first so this Mac has the brain recorded in Application Support.
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/app/build/CORA Desktop.app"
DIST="$ROOT/dist"
DMG="$DIST/CORA-Desktop.dmg"
[ -d "$APP" ] || { echo "error: $APP is missing. Run make app first." >&2; exit 1; }
mkdir -p "$DIST"
STAGE="$ROOT/build/cora-dmg"
rm -rf "$STAGE" "$DMG"
mkdir -p "$STAGE"
ditto "$APP" "$STAGE/CORA Desktop.app"
ln -s /Applications "$STAGE/Applications"
hdiutil create -quiet -volname "CORA Desktop" -srcfolder "$STAGE" -fs APFS -format ULMO -ov "$DMG"
rm -rf "$STAGE"
hdiutil verify -quiet "$DMG"
echo "Built $DMG"
