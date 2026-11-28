import CoreGraphics
import CoreImage
import Foundation

/// The helper's preview buffers: raw 8-bit RGBA in sRGB, no header (Phase 0a).
enum Frame {
    static func image(rgba: Data, width: Int, height: Int) throws -> CGImage {
        guard width > 0, height > 0, rgba.count == width * height * 4,
              let provider = CGDataProvider(data: rgba as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { throw EngineError(message: "The image engine returned a frame of the wrong size") }
        return image
    }

    private static let context = CIContext()

    /// Brightens by `ev` stops in linear light (Core Image works linear), as Python's prophoto_to_srgb did.
    static func exposed(_ image: CGImage, ev: Double) -> CGImage {
        guard ev != 0 else { return image }
        let adjusted = CIImage(cgImage: image).applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: ev])
        return context.createCGImage(adjusted, from: adjusted.extent, format: .RGBA8,
                                     colorSpace: CGColorSpace(name: CGColorSpace.sRGB)) ?? image
    }
}
