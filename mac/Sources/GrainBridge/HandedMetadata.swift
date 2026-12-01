// The host's metadata onto a handed TIFF's result. The helper's save keeps camera EXIF only (Negs
// spektrafilm-io metadata.rs) and writes 72 ppi, so a round trip would drop the host's IPTC, XMP (keywords,
// rating, copyright) and print resolution. The helper stays unmodified (CLAUDE.md non-negotiable 2); this runs after it.
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum HandedMetadata {
    /// Tags that describe the host's file or its develop settings rather than the photo: copying them would
    /// mislabel the result (a second rotation, Lightroom's sliders, another document's history).
    static let skippedPrefixes = ["crs:", "xmpMM:", "photoshop:History", "tiff:Orientation", "exif:PixelXDimension",
                                  "exif:PixelYDimension", "tiff:ImageWidth", "tiff:ImageLength", "tiff:BitsPerSample"]

    /// Our own XMP tag: which render record made this file, so a re-edit finds it whatever the host does to the name.
    static let namespace = "http://ns.doubletree.studio/grainbridge/1.0/"
    static let renderTag = "Render"

    /// Writes `rendered` again to `output` with `hostFile`'s metadata and print resolution, tagged with `renderID`.
    /// The pixels and the colour profile are the helper's, unchanged. `hostFile` is the host's file as it is now, so a
    /// rating or keyword set there after an earlier look is kept.
    static func copy(metadataFrom hostFile: URL, pixelsFrom rendered: URL, to output: URL, renderID: UUID) throws {
        guard let host = CGImageSourceCreateWithURL(hostFile as CFURL, nil),
              let result = CGImageSourceCreateWithURL(rendered as CFURL, nil),
              let pixels = CGImageSourceCreateImageAtIndex(result, 0, nil),
              let destination = CGImageDestinationCreateWithURL(output as CFURL, UTType.tiff.identifier as CFString, 1, nil)
        else { throw EngineError(message: "Could not read the result to add the photo's metadata") }
        let metadata = CGImageMetadataCreateMutable()
        CGImageMetadataRegisterNamespaceForPrefix(metadata, namespace as CFString, "grainbridge" as CFString, nil)
        if let original = CGImageSourceCopyMetadataAtIndex(host, 0, nil) {
            CGImageMetadataEnumerateTagsUsingBlock(original, nil, [kCGImageMetadataEnumerateRecursively: false] as CFDictionary) { path, tag in
                if !skippedPrefixes.contains(where: { (path as String).hasPrefix($0) }) {
                    CGImageMetadataSetTagWithPath(metadata, nil, path, tag)
                }
                return true
            }
        }
        CGImageMetadataSetValueWithPath(metadata, nil, "grainbridge:\(renderTag)" as CFString, renderID.uuidString as CFString)
        let hostProperties = CGImageSourceCopyPropertiesAtIndex(host, 0, nil) as? [CFString: Any] ?? [:]
        var options: [CFString: Any] = [kCGImagePropertyOrientation: 1,
                                        kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFCompression: 1]]
        if let dpi = hostProperties[kCGImagePropertyDPIWidth] { options[kCGImagePropertyDPIWidth] = dpi }
        if let dpi = hostProperties[kCGImagePropertyDPIHeight] { options[kCGImagePropertyDPIHeight] = dpi }
        CGImageDestinationAddImageAndMetadata(destination, pixels, metadata, options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw EngineError(message: "Could not add the photo's metadata to the result")
        }
    }

    /// The render record id a Grain Bridge result carries, matched by namespace so a host that renames the prefix
    /// still counts.
    static func renderID(of file: URL) -> UUID? {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              let metadata = CGImageSourceCopyMetadataAtIndex(source, 0, nil) else { return nil }
        var found: UUID?
        CGImageMetadataEnumerateTagsUsingBlock(metadata, nil, nil) { _, tag in
            if CGImageMetadataTagCopyNamespace(tag) as String? == namespace, CGImageMetadataTagCopyName(tag) as String? == renderTag {
                found = (CGImageMetadataTagCopyValue(tag) as? String).flatMap(UUID.init(uuidString:))
                return false
            }
            return true
        }
        return found
    }
}
