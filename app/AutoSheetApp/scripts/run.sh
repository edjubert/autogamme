#!/bin/bash
# Build + lancement de l'app depuis le terminal, sans Xcode.
#
# Usage :
#   ./scripts/run.sh              build release, remplace l'instance en cours, ouvre l'app
#   ./scripts/run.sh --console    build et exécution au premier plan (logs dans le terminal, Ctrl-C pour quitter)
#   ./scripts/run.sh --debug      build debug (plus rapide) au lieu de release
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG="release"
CONSOLE=0
for arg in "$@"; do
    case "$arg" in
        --console) CONSOLE=1 ;;
        --debug) CONFIG="debug" ;;
        --release) CONFIG="release" ;;
        -h|--help)
            sed -n '2,8p' "$0" | sed 's/^# \{0,1\}//'
            exit 0
            ;;
        *) echo "Option inconnue : $arg" >&2; exit 1 ;;
    esac
done

./scripts/make_app.sh "$CONFIG"

BINARY="$(pwd)/AutoSheetApp.app/Contents/MacOS/AutoSheetApp"

if [ "$CONSOLE" -eq 1 ]; then
    pkill -f "AutoSheetApp.app/Contents/MacOS/AutoSheetApp" 2>/dev/null || true
    exec "$BINARY"
fi

pkill -f "AutoSheetApp.app/Contents/MacOS/AutoSheetApp" 2>/dev/null || true
open AutoSheetApp.app
echo "AutoSheetApp lancé ($CONFIG)."
