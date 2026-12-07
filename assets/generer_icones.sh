#!/bin/bash
# Régénère les icônes d'application depuis les masters SVG de `assets/`.
# Usage : ./assets/generer_icones.sh
set -euo pipefail
cd "$(dirname "$0")/.."

for tool in rsvg-convert iconutil python3; do
    command -v "$tool" >/dev/null 2>&1 || {
        echo "Outil manquant : $tool" >&2
        exit 1
    }
done
python3 -c 'import PIL' 2>/dev/null || {
    echo "Pillow manquant : python3 -m pip install pillow" >&2
    exit 1
}

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# macOS : icône 1024 avec marge transparente et coins arrondis, puis .icns.
ICONSET="$TMP/AppIcon.iconset"
mkdir -p "$ICONSET"
while read -r size name; do
    rsvg-convert -w "$size" -h "$size" \
        assets/logo_appicon_macos.svg -o "$ICONSET/$name.png"
done <<'SPEC'
16 icon_16x16
32 icon_16x16@2x
32 icon_32x32
64 icon_32x32@2x
128 icon_128x128
256 icon_128x128@2x
256 icon_256x256
512 icon_256x256@2x
512 icon_512x512
1024 icon_512x512@2x
SPEC
iconutil -c icns "$ICONSET" -o app/AutoSheetApp/AppIcon.icns
rsvg-convert -w 1024 -h 1024 assets/logo_appicon_macos.svg \
    -o assets/logo_appicon_macos.png

# iOS : icône 1024 en plein cadre, sans canal alpha. Le système applique le
# masque arrondi lui-même, donc le fond doit couvrir les quatre coins.
ASSETS="app/AutoSheetAppiOS/Resources/Assets.xcassets"
APPICON="$ASSETS/AppIcon.appiconset"
mkdir -p "$ASSETS"
rm -rf "$APPICON"
mkdir -p "$APPICON"
rsvg-convert -w 1024 -h 1024 assets/logo_appicon_ios.svg -o "$TMP/ios.png"
python3 - "$TMP/ios.png" "$TMP/ios-flat.png" <<'PY'
import sys
from PIL import Image

source, destination = sys.argv[1], sys.argv[2]
image = Image.open(source).convert("RGBA")
flattened = Image.new("RGB", image.size, "#F7F3EA")
flattened.paste(image, mask=image.getchannel("A"))
flattened.save(destination, "PNG", optimize=True)
PY
cp "$TMP/ios-flat.png" "$APPICON/AppIcon-1024.png"
cp "$TMP/ios-flat.png" assets/logo_appicon_ios.png

cat > "$ASSETS/Contents.json" <<'JSON'
{
  "info" : {
    "author" : "xcode",
    "version" : 1
  }
}
JSON
cat > "$APPICON/Contents.json" <<'JSON'
{
  "images" : [
    {
      "filename" : "AppIcon-1024.png",
      "idiom" : "universal",
      "platform" : "ios",
      "size" : "1024x1024"
    }
  ],
  "info" : {
    "author" : "xcode",
    "version" : 1
  }
}
JSON

python3 -m json.tool "$ASSETS/Contents.json" >/dev/null
python3 -m json.tool "$APPICON/Contents.json" >/dev/null
echo "macOS : app/AutoSheetApp/AppIcon.icns"
echo "iOS   : $APPICON/AppIcon-1024.png"
echo "Aperçus : assets/logo_appicon_macos.png, assets/logo_appicon_ios.png"
