#!/bin/bash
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

BINARY="$(pwd)/Autogamme.app/Contents/MacOS/Autogamme"

if [ "$CONSOLE" -eq 1 ]; then
    pkill -f "Autogamme.app/Contents/MacOS/Autogamme" 2>/dev/null || true
    exec "$BINARY"
fi

pkill -f "Autogamme.app/Contents/MacOS/Autogamme" 2>/dev/null || true
open Autogamme.app
echo "Autogamme lancé ($CONFIG)."
