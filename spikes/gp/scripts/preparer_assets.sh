#!/usr/bin/env bash
# Prépare les entrées du spike : dépendances JS et fichiers d'exemple.
#
# - installé les paquets npm d'alphaTab (node_modules, non versionné) ;
# - copie la MusicXML d'une génération existante (rust/sortie/partition.musicxml)
#   si elle est présente, sinon rappelle comment en produire une.

set -euo pipefail

ICI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RACINE="$ICI/../.."

cd "$ICI/web"
if [ ! -d node_modules ]; then
  echo "npm install dans $ICI/web"
  npm install --silent
else
  echo "node_modules déjà présent"
fi

SOURCE="$RACINE/rust/sortie/partition.musicxml"
DESTINATION="$ICI/web/assets/partition.musicxml"
if [ -f "$SOURCE" ]; then
  cp "$SOURCE" "$DESTINATION"
  echo "MusicXML copiée depuis rust/sortie/partition.musicxml ($(wc -c < "$DESTINATION") octets)"
elif [ -f "$DESTINATION" ]; then
  echo "MusicXML déjà présente : $DESTINATION"
else
  echo "pas de MusicXML : lancez une génération auto_sheet puis relancez ce script" >&2
fi
