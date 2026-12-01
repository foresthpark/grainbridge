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

    /// Writes `rendered` again to `output` with `snapshot`'s metadata and print resolution. The pixels and the
    /// colour profile are the helper's, unchanged.
    static func copy(from snapshot: URL, onto rendered: URL, to output: URL) throws {
        guard let host = CGImageSourceCreateWithURL(snapshot as CFURL, nil),
              let result = CGImageSourceCreateWithURL(rendered as CFURL, nil),
              let pixels = CGImageSourceCreateImageAtIndex(result, 0, nil),
              let destination = CGImageDestinationCreateWithURL(output as CFURL, UTType.tiff.identifier as CFString, 1, nil)
        else { throw EngineError(message: "Could not read the result to add the photo's metadata") }
        let metadata = CGImageMetadataCreateMutable()
        if let original = CGImageSourceCopyMetadataAtIndex(host, 0, nil) {
            CGImageMetadataEnumerateTagsUsingBlock(original, nil, [kCGImageMetadataEnumerateRecursively: false] as CFDictionary) { path, tag in
                if !skippedPrefixes.contains(where: { (path as String).hasPrefix($0) }) {
                    CGImageMetadataSetTagWithPath(metadata, nil, path, tag)
                }
                return true
            }
        }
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
}
