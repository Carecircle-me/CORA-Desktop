#!/bin/sh
# Build dist/CORA-Desktop.dmg: CORA Desktop.app with its brain inside, for a
# Mac with no Command Line Tools, no Python and no clone (macOS 14+, Apple silicon).
#
# Never a local signing identity: that identity runs only on the Mac that
# built it. Without FREEFALL_SIGN_ID the app is ad-hoc signed.
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK="${FREEFALL_DMG_WORK:-$ROOT/build/cora-dmg}"
DIST="${FREEFALL_DMG_DIST:-$ROOT/dist}"
DMG="$DIST/CORA-Desktop.dmg"
HOST_PY="${HOST_PY:-$ROOT/.venv/bin/python}"
HELPER="$ROOT/scripts/dmg_brain.py"

fail() { printf '\nerror: %s\n' "$1" >&2; exit 1; }
step() { printf '\n==> %s\n' "$1"; }

[ "$(uname -s)" = Darwin ] || fail "the DMG is built on macOS"
[ "$(uname -m)" = arm64 ] || fail "the bundled runtime is Apple silicon only"
[ -x "$HOST_PY" ] || fail "run make brain-only first so $HOST_PY exists"
command -v swift >/dev/null 2>&1 || fail "Swift is missing: xcode-select --install"

step "CORA Desktop.app (ad-hoc release build)"
FREEFALL_CONFIG=release FREEFALL_SIGNING=adhoc FREEFALL_LOCAL_SIGN=0 "$ROOT/app/scripts/bundle.sh"

mkdir -p "$WORK" "$DIST"
STAGE="$WORK/stage"
rm -rf "$STAGE"
mkdir -p "$STAGE"
ditto "$ROOT/app/build/CORA Desktop.app" "$STAGE/CORA Desktop.app"
APP="$STAGE/CORA Desktop.app"
strip -S "$APP/Contents/MacOS/CORA Desktop"

step "Bundled brain"
"$HOST_PY" "$HELPER" stage --app "$APP" --cache "$WORK/cache"

step "Signature"
"$HOST_PY" "$HELPER" sign --app "$APP" --work "$WORK"

step "Leak check"
"$HOST_PY" "$HELPER" leaks --app "$APP"

step "CORA-Desktop.dmg"
ROOTDIR="$WORK/dmgroot"
rm -rf "$ROOTDIR" "$DMG"
mkdir -p "$ROOTDIR"
ditto "$APP" "$ROOTDIR/CORA Desktop.app"
ln -s /Applications "$ROOTDIR/Applications"
hdiutil create -quiet -volname "CORA Desktop" -srcfolder "$ROOTDIR" -fs APFS -format ULMO -ov "$DMG"
rm -rf "$ROOTDIR"
hdiutil verify -quiet "$DMG"
( cd "$DIST" && shasum -a 256 CORA-Desktop.dmg > SHA256SUMS )
echo "Built $DMG"
cat "$DIST/SHA256SUMS"
echo "Ad-hoc signed. On another Mac: right-click the app, then Open."
