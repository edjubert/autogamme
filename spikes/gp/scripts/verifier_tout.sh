#!/usr/bin/env bash
# Rejoue la chaîne de validation complète du spike.
#
#   1. écrit un .gp5 depuis rust/fixtures/expected_tablature.json et le relit ;
#   2. relit le .gp5 avec PyGuitarPro (venv local au spike) ;
#   3. relit le .gp5 avec alphaTab (Node) ;
#   4. rend le .gp5 dans une WKWebView et capture une image ;
#   5. si MSCORE est défini, importe le .gp5 dans MuseScore (CLI).
#
# Prérequis :
#   - cargo (Rust) ;
#   - python3 + `python3 -m venv .venv-pygp && .venv-pygp/bin/pip install PyGuitarPro` ;
#   - node + `./scripts/preparer_assets.sh` ;
#   - éventuellement MuseScore 4 : MSCORE="/Applications/MuseScore 4.app/Contents/MacOS/mscore" ./scripts/verifier_tout.sh
#
# Le crate `guitarpro` doit avoir reçu son correctif GP5 pour que MuseScore
# importe le fichier : ./scripts/appliquer_patch.sh

set -euo pipefail

ICI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RACINE="$ICI/../.."
FIXTURE="$RACINE/rust/fixtures/expected_tablature.json"
GP5="$ICI/gp5-prototype/sortie/expected_tablature.gp5"

echo "=== 1/5 écriture du .gp5 (crate guitarpro)"
cd "$ICI/gp5-prototype"
cargo run --quiet -- "$FIXTURE" "$GP5" --title "Fixtures"

echo
echo "=== 2/5 relecture PyGuitarPro"
"$ICI/.venv-pygp/bin/python" verifier_pyguitarpro.py "$GP5" "$FIXTURE"

echo
echo "=== 3/5 relecture alphaTab (Node)"
cd "$ICI/web"
cp "$GP5" assets/expected_tablature.gp5
node verifier_alphatab.mjs assets/expected_tablature.gp5 "$FIXTURE"

echo
echo "=== 4/5 rendu WKWebView"
swift verifier_wkwebview.swift

echo
echo "=== 5/5 import MuseScore"
if [ -n "${MSCORE:-}" ] && [ -x "$MSCORE" ]; then
  cd "$ICI"
  "$MSCORE" -o "$ICI/sortie/musescore_gp5.musicxml" "$GP5" >/dev/null
  python3 - "$ICI/sortie/musescore_gp5.musicxml" <<'PY'
import sys
import xml.etree.ElementTree as ET

racine = ET.parse(sys.argv[1]).getroot()
for part in racine.findall('part'):
    notes = part.findall('.//note')
    hauteurs = [
        (note.findtext('.//step'), note.findtext('.//octave'))
        for note in notes
        if note.find('.//pitch') is not None
    ]
    print(f"MuseScore   : {len(part.findall('measure'))} mesures, {len(notes)} notes, hauteurs {hauteurs}")
PY
else
  echo "MSCORE non défini : import MuseScore ignoré"
fi
