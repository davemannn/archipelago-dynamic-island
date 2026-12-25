#!/bin/bash
# Builds the app with Apple's Command Line Tools. Xcode is not needed.
set -euo pipefail
cd "$(dirname "$0")"

if ! xcrun --find swiftc >/dev/null 2>&1; then
  echo "Command Line Tools are missing. Run: xcode-select --install"
  echo "When that finishes, run this script again."
  exit 1
fi

NAME="Archipelago"        # the app's name; change it here and rebuild
APP="$HOME/Applications/$NAME.app"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

echo "Compiling..."
# "bash build.sh" builds for this Mac. "bash build.sh universal" builds one app for both Intel Macs
# and Apple silicon, which takes about three times as long.
ARCHS="$(uname -m)"
[ "${1:-}" = universal ] && ARCHS="x86_64 arm64"
SOURCES=$(ls *.swift | grep -v make-icon.swift)
SLICES=()
HELPER_FLAGS=()
for ARCH in $ARCHS; do
  xcrun swiftc -O -swift-version 5 -target "$ARCH-apple-macos13.0" $SOURCES -o "$WORK/$NAME-$ARCH"
  SLICES+=("$WORK/$NAME-$ARCH")
  HELPER_FLAGS+=(-arch "$ARCH")
done
xcrun lipo -create "${SLICES[@]}" -output "$WORK/$NAME"

xcrun clang -dynamiclib -fobjc-arc -O2 "${HELPER_FLAGS[@]}" -mmacosx-version-min=13.0 \
  -framework Foundation NowPlayingHelper.m -o "$WORK/NowPlayingHelper.dylib"

pkill -x "$NAME" 2>/dev/null || true
# The app was called TouchIsland before. Remove that copy, but only if it really is this app.
OLD="$HOME/Applications/TouchIsland.app"
if [ "$NAME" != TouchIsland ] && [ "$(defaults read "$OLD/Contents/Info" CFBundleIdentifier 2>/dev/null)" = local.touchisland ]; then
  pkill -x TouchIsland 2>/dev/null || true
  rm -rf "$OLD"
fi
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
cp "$WORK/$NAME" "$APP/Contents/MacOS/$NAME"
cp "$WORK/NowPlayingHelper.dylib" "$APP/Contents/Frameworks/NowPlayingHelper.dylib"
cp AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>local.touchisland</string>
  <key>CFBundleName</key><string>$NAME</string>
  <key>CFBundleExecutable</key><string>$NAME</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.9.1</string>
  <key>CFBundleVersion</key><string>11</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>NSAppleEventsUsageDescription</key>
  <string>$NAME shows and controls what plays in Music and Spotify.</string>
  <key>NSAudioCaptureUsageDescription</key>
  <string>$NAME listens to the music your Mac plays, so the live lines on the Touch Bar can follow the beat. Nothing is saved or sent.</string>
  <key>NSCalendarsUsageDescription</key>
  <string>$NAME shows your next event on the Touch Bar.</string>
  <key>NSCalendarsFullAccessUsageDescription</key>
  <string>$NAME shows your next event on the Touch Bar.</string>
</dict>
</plist>
PLIST
codesign --force --sign - "$APP/Contents/Frameworks/NowPlayingHelper.dylib"
codesign --force --sign - "$APP"

open "$APP"
echo "Done. $NAME is in $APP"
