#!/bin/sh
# Builds the dev app bundle. It must run as a bundle with a fixed identifier so macOS
# attributes the Capture One Automation prompt to it and remembers the answer (Phase 0f).
set -e
cd "$(dirname "$0")"
repo=$(cd .. && pwd)
negs=$repo/vendor/negs
app=build/Film\ Bridge.app

swift build -c release
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/negs-data"
cp .build/release/FilmBridge "$app/Contents/MacOS/FilmBridge"
cp "$negs/target/release/spektrafilm-native" "$app/Contents/MacOS/spektrafilm-native"
# ponytail: only the folders the helper reads; borders and profile sources are unused (70 MB).
cp -R "$negs/data/profiles" "$negs/data/luts" "$negs/data/filters" "$negs"/data/*LICENSE*.txt \
    "$app/Contents/Resources/negs-data/"
cp -R "$repo/applescript" "$app/Contents/Resources/applescript"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>studio.doubletree.filmbridge</string>
<key>CFBundleName</key><string>Film Bridge</string>
<key>CFBundleExecutable</key><string>FilmBridge</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSAppleEventsUsageDescription</key><string>Reads the selected image in Capture One and places the film result next to it.</string>
</dict></plist>
PLIST
codesign --force --deep --sign - "$app"
echo "built $(pwd)/$app"
