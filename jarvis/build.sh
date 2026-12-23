#!/bin/sh
# Builds build/Jarvis.app from the Swift files here with the system Swift compiler.
#   jarvis/build.sh            build only
#   jarvis/build.sh --install  build, then copy to ~/Applications/Jarvis.app
#                                (quits a running copy first). The installed copy is the
#                                one to grant Accessibility and to open at login.
# Signed with your Apple Development identity when available (stable across rebuilds).
set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"
VOICE="$(cd "$HERE/.." && pwd)/bin/jarvis-voice"
APP="$HERE/build/Jarvis.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
swiftc -O -swift-version 5 -target arm64-apple-macos14.2 \
  "$HERE"/*.swift -o "$APP/Contents/MacOS/Jarvis"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>local.skydive-jarvis-voice.jarvis</string>
  <key>CFBundleName</key><string>Jarvis</string>
  <key>CFBundleExecutable</key><string>Jarvis</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.2.0</string>
  <key>JarvisVoiceCommand</key><string>$VOICE</string>
  <key>NSMicrophoneUsageDescription</key><string>Jarvis listens while it is speaking so it can stop when you talk. Sound is examined on this Mac and never saved.</string>
  <key>LSMinimumSystemVersion</key><string>14.2</string>
  <key>LSUIElement</key><true/>
</dict></plist>
PLIST
# Sign with a stable identity so macOS keeps the Accessibility grant across rebuilds:
# $JARVIS_SIGN_ID if set, else the first "Apple Development" identity, else ad-hoc.
SIGN_ID="${JARVIS_SIGN_ID:-$(security find-identity -v -p codesigning 2>/dev/null | sed -n 's/.*) \([0-9A-F]\{40\}\) "Apple Development:.*/\1/p' | head -1)}"
if [ -n "$SIGN_ID" ]; then
  codesign --force --sign "$SIGN_ID" "$APP" >/dev/null
  echo "signed with identity $SIGN_ID"
else
  codesign --force --sign - "$APP" >/dev/null
  echo "signed ad-hoc (Accessibility may need re-approval after each rebuild)"
fi
echo "$APP"

if [ "${1:-}" = "--install" ]; then
  DEST="$HOME/Applications/Jarvis.app"
  pkill -x Jarvis 2>/dev/null && sleep 1 || true
  mkdir -p "$HOME/Applications"
  rm -rf "$DEST"
  cp -R "$APP" "$DEST"
  echo "installed: $DEST"
fi
