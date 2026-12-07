#!/usr/bin/env bash
# Applique le correctif GP5 au crate `guitarpro` du registre Cargo local.
#
# Contexte : guitarpro 0.6.1 écrit les chaînes « int-size » du format GP5 (nom de
# tempo et modèles d'en-tête/pied de page) sans l'octet de longueur attendu par
# le format. Le fichier produit reste lisible par alphaTab et PyGuitarPro, mais
# MuseScore (donc Guitar Pro) désynchronise le flux et n'importe rien.
# Voir ../README.md, section « Défaut du crate guitarpro ».
#
# Le script touche au cache de sources du registre Cargo (~/.cargo/registry),
# pas au dépôt. Il sauvegarde la source d'origine à côté et la restaure avec
# --annuler.
#
# Usage :
#   ./scripts/appliquer_patch.sh            # applique le correctif
#   ./scripts/appliquer_patch.sh --annuler  # restaure la source publiée

set -euo pipefail

VERSION="guitarpro-0.6.1"
ICI="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DIFF="$ICI/../patches/guitarpro-0.6.1-int-size-string.diff"

SOURCE="$(ls -d "$HOME"/.cargo/registry/src/*/"$VERSION" 2>/dev/null | head -1 || true)"
if [ -z "$SOURCE" ]; then
  echo "crate $VERSION absent du registre local : lancez d'abord 'cargo fetch'" >&2
  echo "dans spikes/gp/gp5-prototype." >&2
  exit 1
fi

CIBLE="$SOURCE/src/io/primitive.rs"
SAUVEGARDE="$CIBLE.spike-orig"

case "${1:-}" in
  --annuler)
    if [ -f "$SAUVEGARDE" ]; then
      cp "$SAUVEGARDE" "$CIBLE"
      rm -f "$SAUVEGARDE"
      echo "source publiée restaurée : $CIBLE"
    else
      echo "aucune sauvegarde à restaurer : $CIBLE"
    fi
    ;;
  "")
    if grep -q "encoded.len() as i32 + 1" "$CIBLE"; then
      echo "correctif déjà appliqué : $CIBLE"
    else
      cp "$CIBLE" "$SAUVEGARDE"
      patch -p1 -d "$SOURCE" < "$DIFF"
      echo "correctif appliqué : $CIBLE (sauvegarde : $SAUVEGARDE)"
    fi
    echo "puis : cargo clean -p guitarpro && cargo build"
    ;;
  *)
    echo "argument inconnu : $1" >&2
    exit 2
    ;;
esac
