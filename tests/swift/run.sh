#!/bin/sh
# Offline tests for the app's queue, speech detector and barge-in. No sound, no microphone.
set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"
APP="$HERE/../../jarvis"
OUT="$(mktemp -d)"
trap 'rm -rf "$OUT"' EXIT
swiftc -swift-version 5 -target arm64-apple-macos14.2 \
  "$APP/VoiceOut.swift" "$APP/SpeechDetector.swift" "$APP/BargeIn.swift" "$HERE/main.swift" -o "$OUT/tests"
"$OUT/tests"
