#!/bin/bash
set -euo pipefail

ICI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RACINE="$(cd "$ICI/../.." && pwd)"
CONFIG="debug"

cd "$ICI"
swift build >/dev/null

BUNDLE="$ICI/.build/$CONFIG/Autogamme_Autogamme.bundle"
if [ ! -d "$BUNDLE" ]; then
    echo "Ressources absentes : $BUNDLE" >&2
    exit 1
fi

TEMPORAIRE="$(mktemp -d)"
trap 'rm -rf "$TEMPORAIRE"' EXIT

cat > "$TEMPORAIRE/bundle_module.swift" <<SHIM
import Foundation

extension Bundle {
    static let module = Bundle(path: ProcessInfo.processInfo.environment["AUTOGAMME_BUNDLE"]!)!
}
SHIM

cp "$ICI/scripts/verifier_guitarpro.swift" "$TEMPORAIRE/main.swift"
swiftc -swift-version 5 -O -o "$TEMPORAIRE/verifier" \
    "$ICI/Sources/Autogamme/GuitarProViewer.swift" \
    "$TEMPORAIRE/bundle_module.swift" \
    "$TEMPORAIRE/main.swift"

AUTOGAMME_ROOT="$RACINE" AUTOGAMME_BUNDLE="$BUNDLE" "$TEMPORAIRE/verifier" "$@"
