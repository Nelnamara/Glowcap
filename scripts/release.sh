#!/bin/zsh
# Builds the zip people download: signed with the Developer ID, checked by Apple (notarized), with a checksum.
# Needs a "Developer ID Application" certificate, and once:
#   xcrun notarytool store-credentials glowcap
# Publishes nothing.
set -euo pipefail
cd "${0:A:h}/.."
security find-identity -v -p codesigning | grep -q "Developer ID Application" || { echo "No Developer ID Application certificate on this Mac."; exit 1; }
scripts/make-app.sh
app=build/Glowcap.app
version=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$app/Contents/Info.plist")
zip=build/Glowcap-$version.zip
rm -f "$zip" "$zip.sha256"
ditto -c -k --keepParent "$app" "$zip"
xcrun notarytool submit "$zip" --keychain-profile glowcap --wait
xcrun stapler staple "$app"
rm "$zip"
ditto -c -k --keepParent "$app" "$zip"
spctl --assess --type execute --verbose "$app"
(cd build && shasum -a 256 "${zip:t}" | tee "${zip:t}.sha256")
