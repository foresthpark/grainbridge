#!/bin/sh
# Builds the dev app bundle. It must run as a bundle with a fixed identifier so macOS
# attributes the Capture One Automation prompt to it and remembers the answer (Phase 0f).
set -e
cd "$(dirname "$0")"
repo=$(cd .. && pwd)
negs=$repo/vendor/negs
app=build/Grain\ Bridge.app
# release.sh sets VERSION; a dev build takes the latest release tag, so the title bar never shows a made-up number.
VERSION=${VERSION:-$(git -C "$repo" describe --tags --abbrev=0 2>/dev/null | sed 's/^v//')}
VERSION=${VERSION:-0.0.0}

swift build -c release
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/negs-data"
cp .build/release/GrainBridge "$app/Contents/MacOS/GrainBridge"
cp "$negs/target/release/spektrafilm-native" "$app/Contents/MacOS/spektrafilm-native"
# ponytail: only the folders the helper reads; borders and profile sources are unused (70 MB).
cp -R "$negs/data/profiles" "$negs/data/luts" "$negs/data/filters" "$negs"/data/*LICENSE*.txt \
    "$app/Contents/Resources/negs-data/"
# Grain Bridge's own datasheet stocks (stocks/README.md): the profile goes next to Negs', the recipe (its grain,
# which the helper has no preset for) to Resources/stocks. Never replace a Negs or upstream profile.
for recipe in "$repo"/stocks/*/recipe.json; do
    [ -e "$recipe" ] || continue
    folder=$(dirname "$recipe"); stock=$(basename "$folder")
    if [ -e "$negs/data/profiles/$stock.json" ]; then
        echo "stocks/$stock would replace a Negs or upstream profile of the same name" >&2; exit 1
    fi
    cp "$folder/$stock.json" "$app/Contents/Resources/negs-data/profiles/"
    mkdir -p "$app/Contents/Resources/stocks/$stock"
    cp "$recipe" "$app/Contents/Resources/stocks/$stock/"
done
cp -R "$repo/applescript" "$app/Contents/Resources/applescript"
# The Capture One Scripts menu entries, which the app installs on launch (PresetStore.installOpenEntries).
mkdir -p "$app/Contents/Resources/capture-one"
for script in capture-one/*.applescript; do
    osacompile -o "$app/Contents/Resources/capture-one/$(basename "$script" .applescript).scpt" "$script"
done
# The app icon, made from Assets/AppIcon.png by Assets/make_icon.sh.
cp Assets/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
cp "installer/Grain Bridge.lrtemplate" "$app/Contents/Resources/"
# Licence texts for everything the app ships (HANDOFF §10): this app and Negs (GPL-3.0), the profiles
# (CC BY-SA 4.0, in negs-data), rawler (LGPL-2.1) and LibRaw (LGPL-2.1 or CDDL-1.0) inside the helper.
mkdir -p "$app/Contents/Resources/licenses"
cp "$repo/LICENSE" "$app/Contents/Resources/licenses/GPL-3.0.txt"
cp "$repo/NOTICE" "$app/Contents/Resources/licenses/NOTICE.txt"
cp "$negs/data/SPEKTRAFILM_LICENSE.txt" "$negs/data/FOTUFILM_LICENSE.txt" "$app/Contents/Resources/licenses/"
cp "$negs/vendor/rawler/LICENSE" "$app/Contents/Resources/licenses/rawler-LGPL-2.1.txt"
cp "$negs/vendor/libraw/LICENSE.LGPL" "$app/Contents/Resources/licenses/LibRaw-LGPL-2.1.txt"
cp "$negs/vendor/libraw/LICENSE.CDDL" "$app/Contents/Resources/licenses/LibRaw-CDDL-1.0.txt"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>studio.doubletree.grainbridge</string>
<key>CFBundleName</key><string>Grain Bridge</string>
<key>CFBundleShortVersionString</key><string>$VERSION</string>
<key>CFBundleVersion</key><string>$VERSION</string>
<key>CFBundleExecutable</key><string>GrainBridge</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>CFBundleDocumentTypes</key><array><dict>
  <key>CFBundleTypeName</key><string>TIFF image</string>
  <key>CFBundleTypeRole</key><string>Editor</string>
  <key>LSHandlerRank</key><string>Alternate</string>
  <key>LSItemContentTypes</key><array><string>public.tiff</string></array>
</dict><dict>
  <key>CFBundleTypeName</key><string>Photo</string>
  <key>CFBundleTypeRole</key><string>Viewer</string>
  <key>LSHandlerRank</key><string>Alternate</string>
  <key>LSItemContentTypes</key><array>
    <string>public.camera-raw-image</string><string>public.jpeg</string><string>public.heic</string>
  </array>
</dict></array>
<key>CFBundleURLTypes</key><array><dict>
  <key>CFBundleURLName</key><string>studio.doubletree.grainbridge</string>
  <key>CFBundleURLSchemes</key><array><string>grainbridge</string></array>
</dict></array>
<key>GrainBridgeEngine</key><string>negs $(git -C "$negs" rev-parse --short HEAD)</string>
<key>NSAppleEventsUsageDescription</key><string>Reads the selected image in Capture One and places the film result next to it.</string>
</dict></plist>
PLIST
# Release builds set SIGN_IDENTITY (mac/release.sh): Developer ID, hardened runtime and a timestamp,
# helper first because it is nested. Dev builds are signed ad hoc.
if [ -n "${SIGN_IDENTITY:-}" ]; then
    sign() { codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$@"; }
    sign "$app/Contents/MacOS/spektrafilm-native"
    sign --entitlements GrainBridge.entitlements "$app"
else
    codesign --force --deep --sign - "$app"
fi
# Registers the grainbridge:// scheme that Capture One's Scripts menu uses.
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$app"
echo "built $(pwd)/$app"
