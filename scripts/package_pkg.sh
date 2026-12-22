#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/Chrono.app"
PKG_PATH="$DIST_DIR/Chrono-1.0.0-arm64.pkg"

if [ ! -d "$APP_BUNDLE" ]; then
    "$ROOT_DIR/scripts/build.sh"
fi

echo "==> Building native macOS installer package at $PKG_PATH"
rm -f "$PKG_PATH"
pkgbuild \
    --component "$APP_BUNDLE" \
    --install-location "/Applications" \
    --identifier "com.chrono.macos" \
    --version "1.0.0" \
    "$PKG_PATH"

ls -lh "$PKG_PATH"
echo "==> Package ready: $PKG_PATH"
