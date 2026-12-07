#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

for tool in rsvg-convert iconutil ffmpeg; do
    command -v "$tool" >/dev/null 2>&1 || {
        echo "Missing tool: $tool" >&2
        exit 1
    }
done

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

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
iconutil -c icns "$ICONSET" -o app/Autogamme/AppIcon.icns
rsvg-convert -w 1024 -h 1024 assets/logo_appicon_macos.svg \
    -o assets/logo_appicon_macos.png

ASSETS="app/AutogammeiOS/Resources/Assets.xcassets"
APPICON="$ASSETS/AppIcon.appiconset"
mkdir -p "$ASSETS"
rm -rf "$APPICON"
mkdir -p "$APPICON"
rsvg-convert -w 1024 -h 1024 assets/logo_appicon_ios.svg -o "$TMP/ios.png"
ffmpeg -loglevel error -y -i "$TMP/ios.png" -pix_fmt rgb24 "$APPICON/AppIcon-1024.png"
cp "$APPICON/AppIcon-1024.png" assets/logo_appicon_ios.png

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

echo "macOS: app/Autogamme/AppIcon.icns"
echo "iOS:   $APPICON/AppIcon-1024.png"
echo "Previews: assets/logo_appicon_macos.png, assets/logo_appicon_ios.png"
