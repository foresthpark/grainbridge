import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// What Grain Bridge develops the film from.
/// - raw: the original raw file, read in floating point by the helper: full highlight headroom, no Capture One
///   development. Capture One's white balance is matched (WhiteBalanceMatch.swift); its other edits are not used.
/// - captureOneEdit: a 16-bit export of the variant with all its Capture One edits, clipped at white.
/// Raw is the default (Forest, 2026-11-28).
enum ImageSource: String, CaseIterable, Codable, Identifiable {
    case raw
    case captureOneEdit = "edit"

    static let defaultsKey = "defaultSource"
    var id: String { rawValue }

    var label: String {
        switch self {
        case .raw: "Raw file"
        case .captureOneEdit: "Capture One edit"
        }
    }

    /// The source chosen in Settings, raw unless changed.
    static func preferred(in defaults: UserDefaults) -> ImageSource {
        defaults.string(forKey: defaultsKey).flatMap(ImageSource.init) ?? .raw
    }

    /// Only camera raws take the raw route; a TIFF or JPEG original is opened from its Capture One edit.
    static func isRaw(_ url: URL) -> Bool {
        UTType(filenameExtension: url.pathExtension)?.conforms(to: .rawImage) ?? false
    }

    static func isTIFF(_ url: URL) -> Bool {
        UTType(filenameExtension: url.pathExtension)?.conforms(to: .tiff) ?? false
    }
}

/// An image file's size as the helper develops it: the header's pixels, turned by its orientation tag.
func displaySize(of url: URL) -> (width: Int, height: Int)? {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
          let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
          let width = properties[kCGImagePropertyPixelWidth] as? Int,
          let height = properties[kCGImagePropertyPixelHeight] as? Int
    else { return nil }
    let orientation = properties[kCGImagePropertyOrientation] as? Int ?? 1
    return (5...8).contains(orientation) ? (height, width) : (width, height)
}

extension CGRect {
    /// A crop that leaves the frame as it is (Capture One reports image sizes a pixel short of the crop).
    var isFullFrame: Bool { minX < 0.001 && minY < 0.001 && width > 0.999 && height > 0.999 }
}
