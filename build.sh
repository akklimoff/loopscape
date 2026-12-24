#!/bin/bash
# Usage:
#   ./build.sh              build, install to /Applications and launch
#   ./build.sh --dest DIR   build the bundle into DIR and stop (used by make-dmg.sh)
#   ./build.sh --test       build and run the unit tests, touch nothing else
set -euo pipefail

APP_NAME="Loopscape"
BUNDLE_ID="com.aklimoff.loopscape"
VERSION="2.1"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

if [[ "${1:-}" == "--test" ]]; then
    mkdir -p "$HERE/.build"
    echo "==> compiling tests"
    swiftc -swift-version 5 -target arm64-apple-macosx13.0 \
        -o "$HERE/.build/tests" "$HERE"/Clips/*.swift "$HERE/App/LaunchOptions.swift" "$HERE/App/Player.swift" "$HERE/App/ActivePlayer.swift" "$HERE/App/Track.swift" "$HERE/App/ClipMode.swift" "$HERE/App/Curtain.swift" "$HERE/App/ClipSync.swift" "$HERE"/Tests/*.swift
    "$HERE/.build/tests" "$HERE/Tests/Fixtures"
    echo "==> compiling resolve"
    swiftc -swift-version 5 -O -target arm64-apple-macosx13.0 \
        -o "$HERE/.build/resolve" "$HERE"/Clips/*.swift "$HERE/Tools/resolve/main.swift"
    exit 0
fi

DEST="/Applications"
INSTALL=1
if [[ "${1:-}" == "--dest" ]]; then
    DEST="${2:?--dest needs a directory}"
    INSTALL=0
    mkdir -p "$DEST"
fi
APP="${DEST}/${APP_NAME}.app"

mkdir -p "$HERE/.build"

if [[ ! -f "$HERE/${APP_NAME}.icns" || "$HERE/icon.png" -nt "$HERE/${APP_NAME}.icns" ]]; then
    echo "==> building icon"
    ICONSET="$HERE/.build/${APP_NAME}.iconset"
    rm -rf "$ICONSET"; mkdir -p "$ICONSET"
    for s in 16 32 128 256 512; do
        sips -z $s $s "$HERE/icon.png" --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
        sips -z $((s*2)) $((s*2)) "$HERE/icon.png" --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
    done
    iconutil -c icns "$ICONSET" -o "$HERE/${APP_NAME}.icns"
fi

echo "==> compiling"
swiftc -swift-version 5 -O -target arm64-apple-macosx13.0 \
    -o "$HERE/.build/${APP_NAME}" "$HERE"/App/*.swift "$HERE"/Clips/*.swift

SAVER_NAME="${APP_NAME}Saver"
echo "==> compiling screen saver"
swiftc -swift-version 5 -O -target arm64-apple-macosx13.0 \
    -parse-as-library -emit-library -module-name "${SAVER_NAME}" \
    -framework ScreenSaver \
    -o "$HERE/.build/${SAVER_NAME}" "$HERE/${SAVER_NAME}.swift"

SAVER="$HERE/.build/${SAVER_NAME}.saver"
rm -rf "$SAVER"
mkdir -p "$SAVER/Contents/MacOS"
cp "$HERE/.build/${SAVER_NAME}" "$SAVER/Contents/MacOS/${SAVER_NAME}"
cat > "$SAVER/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>${APP_NAME}</string>
  <key>CFBundleIdentifier</key><string>${BUNDLE_ID}.saver</string>
  <key>CFBundleExecutable</key><string>${SAVER_NAME}</string>
  <key>CFBundlePackageType</key><string>BNDL</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>NSPrincipalClass</key><string>LoopscapeSaverView</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
</dict>
</plist>
PLIST
codesign --force -s - "$SAVER"

echo "==> assembling bundle"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$HERE/.build/${APP_NAME}" "$APP/Contents/MacOS/${APP_NAME}"
cp "$HERE/${APP_NAME}.icns" "$APP/Contents/Resources/${APP_NAME}.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>${APP_NAME}</string>
  <key>CFBundleDisplayName</key><string>${APP_NAME}</string>
  <key>CFBundleIdentifier</key><string>${BUNDLE_ID}</string>
  <key>CFBundleExecutable</key><string>${APP_NAME}</string>
  <key>CFBundleIconFile</key><string>${APP_NAME}</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSAudioCaptureUsageDescription</key><string>Loopscape listens to Spotify or Music while a music video plays, to keep the video lined up with the song. Only the last few seconds are held in memory; nothing is saved or sent.</string>
  <key>NSAppleEventsUsageDescription</key><string>Loopscape reads where Spotify or Music is in the song to keep the music video in sync. It never controls playback.</string>
</dict>
</plist>
PLIST

codesign --force -s - "$APP"

if [[ $INSTALL -eq 0 ]]; then
    cp -R "$SAVER" "$DEST/"
    echo "==> built ${APP}"
    exit 0
fi

echo "==> installing screen saver"
SAVER_DIR="$HOME/Library/Screen Savers"
mkdir -p "$SAVER_DIR"
rm -rf "${SAVER_DIR:?}/${SAVER_NAME}.saver"
cp -R "$SAVER" "$SAVER_DIR/"
# legacyScreenSaver keeps loaded modules cached; a restart picks up the new build.
pkill -f legacyScreenSaver 2>/dev/null || true

# A hand-assembled bundle stays invisible to Spotlight until it is registered.
/System/Library/Frameworks/CoreServices.framework/Versions/A/Frameworks/LaunchServices.framework/Versions/A/Support/lsregister -f "$APP"

# Builds up to 1.0 started the app from a launch agent. Login is now a checkbox in the
# menu, backed by SMAppService, so the old agent would only launch a second copy.
LEGACY_AGENT="$HOME/Library/LaunchAgents/${BUNDLE_ID}.plist"
if [[ -f "$LEGACY_AGENT" ]]; then
    echo "==> removing legacy launch agent"
    launchctl bootout "gui/$(id -u)/${BUNDLE_ID}" 2>/dev/null || true
    rm -f "$LEGACY_AGENT"
fi

pkill -x "${APP_NAME}" 2>/dev/null || true
# The new instance exits if it still sees the old one, so wait for it to be gone.
while pgrep -x "${APP_NAME}" >/dev/null; do sleep 0.2; done
open -a "$APP"

echo "==> done, ${APP_NAME} is running from ${APP}"
