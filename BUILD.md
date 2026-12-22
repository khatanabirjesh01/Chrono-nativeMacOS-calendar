# Building & Packaging Chrono

## Requirements

- Apple Silicon Mac (`arm64`, M1–M5).
- macOS 15.0 or later.
- Xcode Command Line Tools (`swift` 6.0+, `iconutil`, `codesign`, `hdiutil`) or Xcode 16+.

## Automated Tests

Run the full 16-test automated suite (uses mock providers; never touches real user calendars):

```bash
SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk \
swift run --disable-sandbox ChronoTestRunner
```

If full Xcode is installed, you can also open `Chrono.xcodeproj` or `Package.swift` in Xcode and run `Tests/ChronoTests/ChronoTests.swift` via `⌘U`.

## Building `dist/Chrono.app`

```bash
chmod +x scripts/build.sh scripts/package_dmg.sh
./scripts/build.sh
```

What `scripts/build.sh` does:
1. Compiles the optimized `arm64` Release executable (`swift build -c release --arch arm64 --product Chrono`).
2. Assembles `dist/Chrono.app` with `Contents/MacOS/Chrono`, `Contents/Info.plist`, `Contents/Resources/AppIcon.icns`, and `Contents/PkgInfo`.
3. Signs `dist/Chrono.app` using `CHRONO_SIGN_IDENTITY` (defaults to ad-hoc `-`) with `Resources/Chrono.entitlements`.
4. Verifies `arm64` Mach-O architecture and code signature integrity.

## Packaging `dist/Chrono.dmg`

```bash
./scripts/package_dmg.sh
```

Produces a compressed UDZO disk image at `dist/Chrono.dmg` containing `Chrono.app` and a symlink to `/Applications`, then verifies the image with `hdiutil verify`.

## Signing & Notarization Notes

- **Local Development / Personal Use (Default)**: `scripts/build.sh` uses ad-hoc signing (`-`), which is free and requires no Apple Developer Program membership. On first launch on the same Mac, macOS runs it directly; if transferred to another Mac via download/AirDrop, right-click → **Open** (or allow in System Settings → Privacy & Security) is required because ad-hoc builds are not notarized by Apple.
- **Developer ID Signing & Notarization (Optional)**: If you have a paid Apple Developer account, set `CHRONO_SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)"`, run `./scripts/build.sh` and `./scripts/package_dmg.sh`, and notarize with `xcrun notarytool submit dist/Chrono.dmg --keychain-profile ... --wait` followed by `xcrun stapler staple dist/Chrono.dmg`.
- **WidgetKit Extension Registration**: `Sources/ChronoWidgets/ChronoWidgets.swift` provides the full native WidgetKit implementation. Registering a `.appex` widget extension with macOS Notification Center requires building and signing the app + widget extension with a matching App Group entitlement inside Xcode.app.
