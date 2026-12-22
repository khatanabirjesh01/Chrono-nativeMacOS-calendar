#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/Chrono.app"
WIDGET_APPEX="$APP_BUNDLE/Contents/PlugIns/ChronoWidgets.appex"
SIGN_IDENTITY="${CHRONO_SIGN_IDENTITY:--}"

# Select the latest macOS SDK that builds SwiftUI cleanly under Command Line Tools (or Xcode if installed)
if [ -d "/Applications/Xcode.app/Contents/Developer" ]; then
    export SDKROOT="$(xcrun --show-sdk-path)"
elif [ -d "/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk" ]; then
    export SDKROOT="/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk"
else
    export SDKROOT="$(xcrun --show-sdk-path)"
fi

echo "==> Building Chrono & ChronoWidgetsExtension (arm64 Release) using SDK: $SDKROOT"
cd "$ROOT_DIR"

SWIFTPM_FLAGS=(
    -c release
    --arch arm64
    --disable-sandbox
    --cache-path /tmp/swiftpm-cache
    --config-path /tmp/swiftpm-config
    --security-path /tmp/swiftpm-security
)

swift build "${SWIFTPM_FLAGS[@]}" --product Chrono
swift build "${SWIFTPM_FLAGS[@]}" --product ChronoWidgetsExtension

BIN_DIR="$(swift build "${SWIFTPM_FLAGS[@]}" --show-bin-path)"
BINARY="$BIN_DIR/Chrono"
WIDGET_BINARY="$BIN_DIR/ChronoWidgetsExtension"

if [ ! -f "$BINARY" ]; then
    echo "ERROR: Built Chrono binary not found at $BINARY"
    exit 1
fi
if [ ! -f "$WIDGET_BINARY" ]; then
    echo "ERROR: Built ChronoWidgetsExtension binary not found at $WIDGET_BINARY"
    exit 1
fi

echo "==> Assembling $APP_BUNDLE"
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources" "$APP_BUNDLE/Contents/PlugIns"

cp "$BINARY" "$APP_BUNDLE/Contents/MacOS/Chrono"
chmod +x "$APP_BUNDLE/Contents/MacOS/Chrono"
cp "$ROOT_DIR/Resources/Info.plist" "$APP_BUNDLE/Contents/Info.plist"
if [ -f "$ROOT_DIR/Resources/AppIcon.icns" ]; then
    cp "$ROOT_DIR/Resources/AppIcon.icns" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
fi
printf 'APPL????' > "$APP_BUNDLE/Contents/PkgInfo"

echo "==> Embedding WidgetKit Extension: $WIDGET_APPEX"
mkdir -p "$WIDGET_APPEX/Contents/MacOS" "$WIDGET_APPEX/Contents/Resources"
cp "$WIDGET_BINARY" "$WIDGET_APPEX/Contents/MacOS/ChronoWidgets"
chmod +x "$WIDGET_APPEX/Contents/MacOS/ChronoWidgets"
cp "$ROOT_DIR/Resources/Widgets-Info.plist" "$WIDGET_APPEX/Contents/Info.plist"

echo "==> Signing WidgetKit Extension with identity: $SIGN_IDENTITY"
codesign --force --sign "$SIGN_IDENTITY" \
    --entitlements "$ROOT_DIR/Resources/ChronoWidgets.entitlements" \
    "$WIDGET_APPEX"

echo "==> Signing $APP_BUNDLE with identity: $SIGN_IDENTITY"
codesign --force --sign "$SIGN_IDENTITY" \
    --entitlements "$ROOT_DIR/Resources/Chrono.entitlements" \
    "$APP_BUNDLE"

echo "==> Verifying binary architectures & code signatures"
file "$APP_BUNDLE/Contents/MacOS/Chrono"
file "$WIDGET_APPEX/Contents/MacOS/ChronoWidgets"
codesign --verify --strict --verbose=2 "$WIDGET_APPEX"
codesign --verify --deep --strict --verbose=2 "$APP_BUNDLE"

echo "==> Build succeeded: $APP_BUNDLE (with embedded ChronoWidgets.appex)"
