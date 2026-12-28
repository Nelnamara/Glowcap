#!/bin/zsh
# Builds build/Glowcap.app for Apple silicon and Intel. Signs it with a Developer ID if this Mac has one,
# else with any signing identity, else ad hoc. Only a Developer ID build can be given to other people.
set -euo pipefail
cd "${0:A:h}/.."
swift build -c release --arch arm64 --arch x86_64 --product Glowcap
bin=$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)
app=build/Glowcap.app
rm -rf "$app" build/AppIcon.iconset
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" build/AppIcon.iconset
cp "$bin/Glowcap" "$app/Contents/MacOS/"
cp Support/Info.plist "$app/Contents/"
swift scripts/icon.swift build/icon.png
for s in 16 32 128 256 512; do
  sips -z $s $s build/icon.png --out build/AppIcon.iconset/icon_${s}x${s}.png >/dev/null
  sips -z $((s*2)) $((s*2)) build/icon.png --out build/AppIcon.iconset/icon_${s}x${s}@2x.png >/dev/null
done
iconutil -c icns build/AppIcon.iconset -o "$app/Contents/Resources/AppIcon.icns"
ids=$(security find-identity -v -p codesigning)
id=$(awk '/Developer ID Application/ {print $2; exit}' <<< "$ids")
stamp=--timestamp
if [[ -z $id ]]; then id=$(awk '/[0-9]+\)/ {print $2; exit}' <<< "$ids"); stamp=--timestamp=none; fi
codesign --force --options runtime $stamp --sign "${id:--}" "$app"
echo "Built $app ($(lipo -archs "$app/Contents/MacOS/Glowcap"))"
