#!/bin/bash
# Fabrique un vrai bundle AutoSheetApp.app à partir du package SwiftPM.
# Sans bundle, macOS ne considère pas l'app comme active : la fenêtre s'affiche
# mais les frappes clavier (et le collage) ne lui parviennent pas.
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release

APP="AutoSheetApp.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/AutoSheetApp "$APP/Contents/MacOS/AutoSheetApp"
cp Info.plist "$APP/Contents/Info.plist"
plutil -lint "$APP/Contents/Info.plist" >/dev/null
codesign --force --deep --sign - "$APP" 2>/dev/null || true

echo "Bundle prêt : $(pwd)/$APP"
echo "Lancement : open \"$(pwd)/$APP\""
