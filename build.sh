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
# and Apple silicon, which takes about three times as long. "bash build.sh check" only looks for
# mistakes: nothing is built, installed or opened.
ARCHS="$(uname -m)"
if [ "${1:-}" = universal ] || [ "${1:-}" = check ]; then ARCHS="x86_64 arm64"; fi
SOURCES=(Sources/*.swift)
if [ "${1:-}" = check ]; then
  check() {
    xcrun swiftc -typecheck -swift-version 5 -target "$1-apple-macos13.0" "${SOURCES[@]}" &&
      xcrun clang -fsyntax-only -fobjc-arc -arch "$1" -mmacosx-version-min=13.0 Sources/NowPlayingHelper.m &&
      echo "$1: no mistakes found"
  }
  JOBS=()
  for ARCH in $ARCHS; do check "$ARCH" & JOBS+=($!); done
  for JOB in "${JOBS[@]}"; do wait "$JOB"; done
  exit 0
fi

SLICES=()
HELPER_FLAGS=()
for ARCH in $ARCHS; do
  xcrun swiftc -O -swift-version 5 -target "$ARCH-apple-macos13.0" "${SOURCES[@]}" -o "$WORK/$NAME-$ARCH"
  SLICES+=("$WORK/$NAME-$ARCH")
  HELPER_FLAGS+=(-arch "$ARCH")
done
xcrun lipo -create "${SLICES[@]}" -output "$WORK/$NAME"

xcrun clang -dynamiclib -fobjc-arc -O2 "${HELPER_FLAGS[@]}" -mmacosx-version-min=13.0 \
  -framework Foundation Sources/NowPlayingHelper.m -o "$WORK/NowPlayingHelper.dylib"

pkill -x "$NAME" 2>/dev/null || true
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
cp "$WORK/$NAME" "$APP/Contents/MacOS/$NAME"
cp "$WORK/NowPlayingHelper.dylib" "$APP/Contents/Frameworks/NowPlayingHelper.dylib"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>io.github.davemannn.archipelago</string>
  <key>CFBundleName</key><string>$NAME</string>
  <key>CFBundleExecutable</key><string>$NAME</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.16</string>
  <key>CFBundleVersion</key><string>19</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>CFBundleURLTypes</key>
  <array><dict>
    <key>CFBundleURLName</key><string>io.github.davemannn.archipelago</string>
    <key>CFBundleURLSchemes</key><array><string>archipelago</string></array>
  </dict></array>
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
