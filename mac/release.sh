#!/bin/sh
# Builds a signed, notarized and stapled installer: mac/build/Grain-Bridge-<version>.pkg. It installs the app in
# /Applications and Capture One's Scripts menu entries (installer/scripts/postinstall), and ends with the two steps
# only the user can do (installer/resources/conclusion.html).
# Needs "Developer ID Application" and "Developer ID Installer" certificates in the keychain, and notary
# credentials stored once with
#   xcrun notarytool store-credentials grainbridge --apple-id <Apple ID> --team-id <team id>
# Usage: VERSION=0.1.0 mac/release.sh
set -e
cd "$(dirname "$0")"
VERSION=${VERSION:-0.1.0}
identity() { security find-identity -v | sed -n "s/.*\"\(Developer ID $1: [^\"]*\)\".*/\1/p" | head -1; }
app_identity=$(identity Application)
installer_identity=$(identity Installer)
[ -n "$app_identity" ] || { echo "No Developer ID Application certificate in the keychain."; exit 1; }
[ -n "$installer_identity" ] || { echo "No Developer ID Installer certificate in the keychain."; exit 1; }
echo "signing as $app_identity"

SIGN_IDENTITY=$app_identity VERSION=$VERSION ./make_app.sh
app="build/Grain Bridge.app"
codesign --verify --strict --deep "$app"

work=$(mktemp -d)
mkdir "$work/root"
cp -R "$app" "$work/root/"
# Installs to /Applications even when a copy of the app exists elsewhere (no bundle relocation).
pkgbuild --analyze --root "$work/root" "$work/component.plist"
plutil -replace 0.BundleIsRelocatable -bool NO "$work/component.plist"
pkgbuild --root "$work/root" --component-plist "$work/component.plist" --install-location /Applications \
    --scripts installer/scripts --identifier studio.doubletree.grainbridge.pkg --version "$VERSION" \
    "$work/GrainBridge.pkg"

# The product archive adds the title, the closing page and the Apple Silicon requirement.
productbuild --synthesize --package "$work/GrainBridge.pkg" "$work/distribution.xml"
sed -i '' -e 's#hostArchitectures="[^"]*"#hostArchitectures="arm64"#' \
    -e 's#</installer-gui-script>#<title>Grain Bridge</title><conclusion file="conclusion.html" mime-type="text/html"/></installer-gui-script>#' \
    "$work/distribution.xml"
pkg="build/Grain-Bridge-$VERSION.pkg"
rm -f "$pkg"
productbuild --distribution "$work/distribution.xml" --resources installer/resources --package-path "$work" \
    --sign "$installer_identity" --timestamp "$pkg"
rm -rf "$work"

xcrun notarytool submit "$pkg" --keychain-profile grainbridge --wait
xcrun stapler staple "$pkg"
spctl --assess --type install --verbose "$pkg"
echo "released $(pwd)/$pkg"
