#!/bin/sh
# Makes AppIcon.icns from AppIcon.png (the full-bleed artwork): the artwork inside macOS's icon shape (an 824 pt
# rounded square on a 1024 pt canvas, Apple's icon grid), then every size iconutil wants. Run after changing
# AppIcon.png; make_app.sh copies the result into the app.
set -e
cd "$(dirname "$0")"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swift - AppIcon.png "$work/icon_1024.png" <<'SWIFT'
import AppKit
let source = NSImage(contentsOfFile: CommandLine.arguments[1])!
let canvas = 1024.0, side = 824.0, radius = 185.0
let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(canvas), pixelsHigh: Int(canvas), bitsPerSample: 8,
                              samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
let frame = NSRect(x: (canvas - side) / 2, y: (canvas - side) / 2, width: side, height: side)
NSBezierPath(roundedRect: frame, xRadius: radius, yRadius: radius).addClip()
source.draw(in: frame, from: .zero, operation: .copy, fraction: 1)
NSGraphicsContext.restoreGraphicsState()
try! bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
SWIFT
set_dir="$work/AppIcon.iconset"
mkdir "$set_dir"
for size in 16 32 128 256 512; do
    sips -z $size $size "$work/icon_1024.png" --out "$set_dir/icon_${size}x${size}.png" >/dev/null
    double=$((size * 2))
    sips -z $double $double "$work/icon_1024.png" --out "$set_dir/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$set_dir" -o AppIcon.icns
echo "wrote $(pwd)/AppIcon.icns"
