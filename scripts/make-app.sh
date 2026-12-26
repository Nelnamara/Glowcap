#!/bin/zsh
# Builds build/PaintDeck.app, signed with the first signing identity on this Mac (or ad hoc).
set -euo pipefail
cd "${0:A:h}/.."
swift build -c release --product PaintDeck
app=build/PaintDeck.app
rm -rf "$app" build/AppIcon.iconset
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" build/AppIcon.iconset
cp .build/release/PaintDeck "$app/Contents/MacOS/"
cp Support/Info.plist "$app/Contents/"
swift scripts/icon.swift build/icon.png
for s in 16 32 128 256 512; do
  sips -z $s $s build/icon.png --out build/AppIcon.iconset/icon_${s}x${s}.png >/dev/null
  sips -z $((s*2)) $((s*2)) build/icon.png --out build/AppIcon.iconset/icon_${s}x${s}@2x.png >/dev/null
done
iconutil -c icns build/AppIcon.iconset -o "$app/Contents/Resources/AppIcon.icns"
id=$(security find-identity -v -p codesigning | awk '/[0-9]+\)/ {print $2; exit}')
codesign --force --options runtime --sign "${id:--}" "$app"
echo "Built $app"
