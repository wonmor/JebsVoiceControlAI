#!/bin/zsh
# Builds "build/Jeb's Voice Control AI.app".
#   CONFIG=debug        development build (default: release)
#   SIGN_IDENTITY=...   a code signing identity, so macOS keeps the permissions between builds (default: ad hoc)
#   OUTPUT=...          where to put the app (default: build)
[ "$(uname -m)" = arm64 ] || exec arch -arm64 /bin/zsh "$0" "$@"
set -euo pipefail
cd "$(dirname "$0")/.."
CONFIG=${CONFIG:-release}
OUTPUT=${OUTPUT:-build}
APP="$OUTPUT/Jeb's Voice Control AI.app"

xcrun swift build -c "$CONFIG" --product JebsVoiceControlAI
BIN=$(xcrun swift build -c "$CONFIG" --show-bin-path)

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/JebsVoiceControlAI" "$APP/Contents/MacOS/"
cp Resources/Info.plist "$APP/Contents/"
cp Resources/AppIcon.icns LICENSE "$APP/Contents/Resources/"
codesign --force --options runtime --entitlements Resources/App.entitlements --sign "${SIGN_IDENTITY:--}" "$APP"
codesign --verify --strict "$APP"
echo "Built $APP"
