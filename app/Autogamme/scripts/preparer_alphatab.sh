#!/usr/bin/env bash
set -euo pipefail

VERSION="1.9.0"

ICI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DESTINATION="$ICI/Resources/alphaTab"
TEMPORAIRE="$(mktemp -d)"
trap 'rm -rf "$TEMPORAIRE"' EXIT

cd "$TEMPORAIRE"
npm pack --silent "@coderline/alphatab@$VERSION" >/dev/null
tar xzf "coderline-alphatab-$VERSION.tgz"
DIST="$TEMPORAIRE/package/dist"

mkdir -p "$DESTINATION/font" "$DESTINATION/soundfont"
cp "$DIST/alphaTab.min.js" "$DESTINATION/"
cp "$DIST/font/Bravura.woff2" "$DIST/font/Bravura.woff" "$DIST/font/Bravura.otf" "$DESTINATION/font/"
cp "$DIST/soundfont/sonivox.sf3" "$DESTINATION/soundfont/"
cp "$TEMPORAIRE/package/LICENSE" "$DESTINATION/LICENSE-alphaTab.txt"
cp "$TEMPORAIRE/package/LICENSE.header" "$DESTINATION/LICENSE-alphaTab.header.txt"
cp "$DIST/font/Bravura-OFL.txt" "$DESTINATION/LICENSE-Bravura-OFL.txt"
cp "$DIST/soundfont/LICENSE" "$DESTINATION/LICENSE-sonivox.txt"

echo "Actifs alphaTab $VERSION copiés dans $DESTINATION"
