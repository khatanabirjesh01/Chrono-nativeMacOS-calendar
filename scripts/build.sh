#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/Chrono.app"
SIGN_IDENTITY="${CHRONO_SIGN_IDENTITY:--}"

# Select the latest macOS SDK that builds SwiftUI cleanly under Command Line Tools (or Xcode if installed)
if [ -d "/Applications/Xcode.app/Contents/Developer" ]; then
    export SDKROOT="$(xcrun --show-sdk-path)"
elif [ -d "/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk" ]; then
    export SDKROOT="/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk"
else
    export SDKROOT="$(xcrun --show-sdk-path)"
fi

echo "==> Building Chrono (arm64 Release) using SDK: $SDKROOT"
cd "$ROOT_DIR"

swift build \
    -c release \
    --arch arm64 \
    --disable-sandbox \
    --cache-path /tmp/swiftpm-cache \
    --config-path /tmp/swiftpm-config \
    --security-path /tmp/swiftpm-security \
    --product Chrono

BIN_DIR="$(swift build -c release --arch arm64 --disable-sandbox --cache-path /tmp/swiftpm-cache --config-path /tmp/swiftpm-config --security-path /tmp/swiftpm-security --show-bin-path)"
BINARY="$BIN_DIR/Chrono"

if [ ! -f "$BINARY" ]; then
    echo "ERROR: Built Chrono binary not found at $BINARY"
    exit 1
fi

echo "==> Assembling $APP_BUNDLE"
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"

cp "$BINARY" "$APP_BUNDLE/Contents/MacOS/Chrono"
chmod +x "$APP_BUNDLE/Contents/MacOS/Chrono"
cp "$ROOT_DIR/Resources/Info.plist" "$APP_BUNDLE/Contents/Info.plist"
if [ -f "$ROOT_DIR/Resources/AppIcon.icns" ]; then
    cp "$ROOT_DIR/Resources/AppIcon.icns" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
fi
printf 'APPL????' > "$APP_BUNDLE/Contents/PkgInfo"

echo "==> Signing $APP_BUNDLE with identity: $SIGN_IDENTITY"
codesign --force --deep --sign "$SIGN_IDENTITY" \
    --entitlements "$ROOT_DIR/Resources/Chrono.entitlements" \
    "$APP_BUNDLE"

echo "==> Verifying binary architecture & code signature"
file "$APP_BUNDLE/Contents/MacOS/Chrono"
codesign --verify --deep --strict --verbose=2 "$APP_BUNDLE"

echo "==> Build succeeded: $APP_BUNDLE"
