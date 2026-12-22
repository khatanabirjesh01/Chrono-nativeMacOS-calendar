#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/Chrono.app"
DMG_PATH="$DIST_DIR/Chrono.dmg"
STAGING_DIR="$(mktemp -d /tmp/chrono-dmg-staging.XXXXXX)"

cleanup() {
    rm -rf "$STAGING_DIR"
}
trap cleanup EXIT

if [ ! -d "$APP_BUNDLE" ]; then
    echo "==> dist/Chrono.app not found; running scripts/build.sh first..."
    "$ROOT_DIR/scripts/build.sh"
fi

echo "==> Preparing DMG staging directory"
cp -R "$APP_BUNDLE" "$STAGING_DIR/Chrono.app"
ln -s /Applications "$STAGING_DIR/Applications"

echo "==> Creating compressed UDZO disk image at $DMG_PATH"
rm -f "$DMG_PATH"

if diskutil image create from "$STAGING_DIR" --volumeName "Chrono" --format UDZO "$DMG_PATH" 2>/dev/null; then
    echo "==> Created DMG via diskutil image create"
else
    echo "==> Falling back to hdiutil create"
    hdiutil create \
        -volname "Chrono" \
        -srcfolder "$STAGING_DIR" \
        -ov \
        -format UDZO \
        "$DMG_PATH"
fi

echo "==> Verifying DMG integrity"
hdiutil verify "$DMG_PATH"
ls -lh "$DMG_PATH"

echo "==> DMG ready: $DMG_PATH"
