#!/bin/bash
# Builds ClaudeBro and assembles a runnable .app bundle (no Xcode required).
set -euo pipefail

cd "$(dirname "$0")"

CONFIG="${1:-release}"
APP="build/ClaudeBro.app"

echo "==> swift build -c $CONFIG"
swift build -c "$CONFIG"

BIN="$(swift build -c "$CONFIG" --show-bin-path)/ClaudeBro"

echo "==> assembling $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/ClaudeBro"
cp Resources/Info.plist "$APP/Contents/Info.plist"
[ -f Resources/AppIcon.icns ] && cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

# Ad-hoc signature — required for UNUserNotificationCenter to accept the bundle.
echo "==> codesign (ad-hoc)"
codesign --force --deep --sign - "$APP"

echo "==> done: $APP"
echo "    run:     open $APP"
echo "    install: cp -R $APP /Applications/"
