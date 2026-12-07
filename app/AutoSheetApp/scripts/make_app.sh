#!/bin/bash
# Fabrique un vrai bundle AutoSheetApp.app à partir du package SwiftPM.
# Sans bundle, macOS ne considère pas l'app comme active : la fenêtre s'affiche
# mais les frappes clavier (et le collage) ne lui parviennent pas.
#
# Usage : ./scripts/make_app.sh [debug|release]  (release par défaut)
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG="${1:-release}"
case "$CONFIG" in
    debug) swift build ;;
    release) swift build -c release ;;
    *) echo "Configuration inconnue : $CONFIG (debug ou release)" >&2; exit 1 ;;
esac

APP="AutoSheetApp.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp ".build/$CONFIG/AutoSheetApp" "$APP/Contents/MacOS/AutoSheetApp"
cp Info.plist "$APP/Contents/Info.plist"
cp AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
plutil -lint "$APP/Contents/Info.plist" >/dev/null
# Ressources du paquet (page alphaTab, police, soundfont) : Bundle.module les
# cherche dans Contents/Resources du bundle de l'app.
for bundle in .build/"$CONFIG"/*.bundle; do
    [ -e "$bundle" ] || continue
    cp -R "$bundle" "$APP/Contents/Resources/"
done
codesign --force --deep --sign - "$APP" 2>/dev/null || true

echo "Bundle prêt : $(pwd)/$APP"
