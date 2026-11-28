#!/bin/sh
# Builds a signed, notarized and stapled DMG: mac/build/Grain-Bridge-<version>.dmg.
# Needs a "Developer ID Application" certificate in the keychain and notary credentials stored once with
#   xcrun notarytool store-credentials grainbridge --apple-id <Apple ID> --team-id <team id>
# Usage: VERSION=0.1.0 mac/release.sh
set -e
cd "$(dirname "$0")"
VERSION=${VERSION:-0.1.0}
identity=$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application: [^"]*\)".*/\1/p' | head -1)
[ -n "$identity" ] || { echo "No Developer ID Application certificate in the keychain."; exit 1; }
echo "signing as $identity"

SIGN_IDENTITY=$identity VERSION=$VERSION ./make_app.sh
app="build/Grain Bridge.app"
codesign --verify --strict --deep "$app"

# The DMG holds the app and an Applications shortcut to drag it onto.
stage=$(mktemp -d)
cp -R "$app" "$stage/"
ln -s /Applications "$stage/Applications"
dmg="build/Grain-Bridge-$VERSION.dmg"
rm -f "$dmg"
hdiutil create -volname "Grain Bridge" -srcfolder "$stage" -ov -format UDZO "$dmg"
rm -rf "$stage"
codesign --force --timestamp --sign "$identity" "$dmg"

xcrun notarytool submit "$dmg" --keychain-profile grainbridge --wait
xcrun stapler staple "$dmg"
spctl --assess --type open --context context:primary-signature --verbose "$dmg"
echo "released $(pwd)/$dmg"
