#!/bin/bash
# Builds TouchIsland with Apple's Command Line Tools. Xcode is not needed.
set -euo pipefail
cd "$(dirname "$0")"

if ! xcrun --find swiftc >/dev/null 2>&1; then
  echo "Command Line Tools are missing. Run: xcode-select --install"
  echo "When that finishes, run this script again."
  exit 1
fi

APP="$HOME/Applications/TouchIsland.app"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

echo "Compiling..."
xcrun swiftc -O -swift-version 5 -target "$(uname -m)-apple-macos13.0" \
  main.swift Prefs.swift NowPlaying.swift System.swift TouchBarViews.swift \
  ScreenIsland.swift SettingsWindow.swift Banner.swift Shelf.swift -o "$WORK/TouchIsland"

xcrun clang -dynamiclib -fobjc-arc -O2 -mmacosx-version-min=13.0 -framework Foundation \
  NowPlayingHelper.m -o "$WORK/NowPlayingHelper.dylib"

pkill -x TouchIsland 2>/dev/null || true
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
cp "$WORK/TouchIsland" "$APP/Contents/MacOS/TouchIsland"
cp "$WORK/NowPlayingHelper.dylib" "$APP/Contents/Frameworks/NowPlayingHelper.dylib"
cp AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>local.touchisland</string>
  <key>CFBundleName</key><string>TouchIsland</string>
  <key>CFBundleExecutable</key><string>TouchIsland</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.4</string>
  <key>CFBundleVersion</key><string>4</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>NSAppleEventsUsageDescription</key>
  <string>TouchIsland shows and controls what plays in Music and Spotify.</string>
  <key>NSCalendarsUsageDescription</key>
  <string>TouchIsland shows your next event on the Touch Bar.</string>
  <key>NSCalendarsFullAccessUsageDescription</key>
  <string>TouchIsland shows your next event on the Touch Bar.</string>
</dict>
</plist>
PLIST
codesign --force --sign - "$APP/Contents/Frameworks/NowPlayingHelper.dylib"
codesign --force --sign - "$APP"

open "$APP"
echo "Done. TouchIsland is in $APP"
