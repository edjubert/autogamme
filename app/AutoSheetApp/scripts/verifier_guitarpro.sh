#!/bin/bash
# Vérifie le visualiseur Guitar Pro hors écran, sans lancer l'app.
#
# Compile verifier_guitarpro.swift avec les sources réelles de l'app
# (GuitarProViewer.swift), charge le fichier donné dans une WKWebView via le
# même WKURLSchemeHandler, compare les notes au document du spike et vérifie que
# la lecture avance. Écrit une capture dans /tmp/autosheet-visualiseur.png.
#
# Usage :
#   ./scripts/verifier_guitarpro.sh                     # GP5 du spike
#   ./scripts/verifier_guitarpro.sh chemin/vers/fichier.gpx
set -euo pipefail

ICI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RACINE="$(cd "$ICI/../.." && pwd)"
CONFIG="debug"

cd "$ICI"
swift build >/dev/null

BUNDLE="$ICI/.build/$CONFIG/AutoSheetApp_AutoSheetApp.bundle"
if [ ! -d "$BUNDLE" ]; then
    echo "Ressources absentes : $BUNDLE" >&2
    exit 1
fi

TEMPORAIRE="$(mktemp -d)"
trap 'rm -rf "$TEMPORAIRE"' EXIT

# Bundle.module n'existe que dans un build SwiftPM : on le remplace pour la
# compilation hors paquet.
cat > "$TEMPORAIRE/bundle_module.swift" <<SHIM
import Foundation

extension Bundle {
    static let module = Bundle(path: ProcessInfo.processInfo.environment["AUTOSHEET_BUNDLE"]!)!
}
SHIM

cp "$ICI/scripts/verifier_guitarpro.swift" "$TEMPORAIRE/main.swift"
swiftc -swift-version 5 -O -o "$TEMPORAIRE/verifier" \
    "$ICI/Sources/AutoSheetApp/GuitarProViewer.swift" \
    "$TEMPORAIRE/bundle_module.swift" \
    "$TEMPORAIRE/main.swift"

AUTOSHEET_ROOT="$RACINE" AUTOSHEET_BUNDLE="$BUNDLE" "$TEMPORAIRE/verifier" "$@"
