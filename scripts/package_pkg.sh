#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/Chrono.app"
PKG_PATH="$DIST_DIR/Chrono-1.0.0-arm64.pkg"
STAGE_ROOT="$(mktemp -d /tmp/chrono-pkg-root.XXXXXX)"

cleanup() {
    rm -rf "$STAGE_ROOT"
}
trap cleanup EXIT

if [ ! -d "$APP_BUNDLE" ]; then
    "$ROOT_DIR/scripts/build.sh"
fi

echo "==> Staging Chrono.app for macOS installer package"
mkdir -p "$STAGE_ROOT/Applications"
cp -R "$APP_BUNDLE" "$STAGE_ROOT/Applications/Chrono.app"

echo "==> Building native macOS installer package at $PKG_PATH"
rm -f "$PKG_PATH"
pkgbuild \
    --root "$STAGE_ROOT" \
    --identifier "com.chrono.macos" \
    --version "1.0.0" \
    --install-location "/" \
    "$PKG_PATH"

ls -lh "$PKG_PATH"
pkgutil --payload-files "$PKG_PATH" | head -n 15
echo "==> Package ready: $PKG_PATH"
