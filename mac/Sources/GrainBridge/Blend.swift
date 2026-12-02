// Strength (IMPLEMENTATION Step 27): the film render mixed with the original in linear light. Core Image's working
// space is linear, so its compositing filters mix light, not encoded values.
import Accelerate
import CoreImage
import Foundation
import ImageIO

enum Blend {
    /// Below this the grain-free film is treated as black and the grain ratio as 1. Saturated wide-gamut colours go
    /// negative in Core Image's linear sRGB working space, where a plain ratio would blow up.
    private static let ratioFloor = 1e-3
    /// Grain multiplies density, so its ratio stays near 1; the clamp only guards odd pixels near the floor.
    static let ratioRange: ClosedRange<Float> = 0.5...2
    private static let context = CIContext()
    /// For Apply's full-resolution writes: nothing cached between photos.
    private static let writeContext = CIContext(options: [.cacheIntermediates: false])

    static func plain(film: CIImage, original: CIImage, strength: Double) -> CIImage {
        film.applyingFilter("CIDissolveTransition", parameters: [
            kCIInputTargetImageKey: fitted(original, to: film.extent), kCIInputTimeKey: 1 - strength,
        ]).cropped(to: film.extent)
    }

    /// A plain blend of two frames, as an 8-bit sRGB image for the screen.
    static func plain(film: CGImage, original: CGImage, strength: Double) -> CGImage? {
        cgImage(plain(film: CIImage(cgImage: film), original: CIImage(cgImage: original), strength: strength))
    }

    /// The plain blend of the grain-free film, times the grain: film over film without grain.
    static func keepingGrain(film: CIImage, filmWithoutGrain: CIImage, original: CIImage, strength: Double) throws -> CIImage {
        let base = plain(film: filmWithoutGrain, original: original, strength: strength)
        // Core Image's divide blend clamps at 1, which would drop the brighter half of the grain.
        return try GrainRatioKernel.apply(withExtent: film.extent, inputs: [base, film, filmWithoutGrain],
                                          arguments: ["floor": ratioFloor])
    }

    /// 8-bit sRGB, for the preview.
    static func cgImage(_ image: CIImage) -> CGImage? {
        context.createCGImage(image, from: image.extent, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
    }

    /// Writes `image` as an RGB TIFF (no fourth channel) in the colour space of `reference`, at 8 or 16 bits.
    static func writeTIFF(_ image: CIImage, to url: URL, colorSpaceOf reference: URL, bitDepth: Int) throws {
        guard let source = CGImageSourceCreateWithURL(reference as CFURL, nil),
              let space = CGImageSourceCreateImageAtIndex(source, 0, nil)?.colorSpace
        else { throw EngineError(message: "Could not read the colour space of \(reference.lastPathComponent).") }
        let width = Int(image.extent.width), height = Int(image.extent.height), bytes = bitDepth == 8 ? 1 : 2
        var rgba = Data(count: width * height * 4 * bytes)
        rgba.withUnsafeMutableBytes { buffer in
            writeContext.render(image, toBitmap: buffer.baseAddress!, rowBytes: width * 4 * bytes, bounds: image.extent,
                           format: bitDepth == 8 ? .RGBA8 : .RGBA16, colorSpace: space)
        }
        // ImageIO keeps a skipped fourth channel, and a handed TIFF must be RGB without one.
        var rgb = Data(count: width * height * 3 * bytes)
        rgba.withUnsafeMutableBytes { from in
            rgb.withUnsafeMutableBytes { to in
                var source = vImage_Buffer(data: from.baseAddress, height: vImagePixelCount(height),
                                           width: vImagePixelCount(width), rowBytes: width * 4 * bytes)
                var destination = vImage_Buffer(data: to.baseAddress, height: vImagePixelCount(height),
                                                width: vImagePixelCount(width), rowBytes: width * 3 * bytes)
                _ = bitDepth == 8
                    ? vImageConvert_RGBA8888toRGB888(&source, &destination, vImage_Flags(kvImageNoFlags))
                    : vImageConvert_RGBA16UtoRGB16U(&source, &destination, vImage_Flags(kvImageNoFlags))
            }
        }
        // RGBA16 renders in native (little-endian) order.
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue).union(bitDepth == 8 ? [] : .byteOrder16Little)
        guard let provider = CGDataProvider(data: rgb as CFData),
              let opaque = CGImage(width: width, height: height, bitsPerComponent: bitDepth, bitsPerPixel: bitDepth * 3,
                                   bytesPerRow: width * 3 * bytes, space: space, bitmapInfo: info, provider: provider,
                                   decode: nil, shouldInterpolate: false, intent: .defaultIntent),
              let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.tiff" as CFString, 1, nil)
        else { throw EngineError(message: "Could not write the blended result.") }
        CGImageDestinationAddImage(destination, opaque, nil)
        guard CGImageDestinationFinalize(destination) else { throw EngineError(message: "Could not write the blended result.") }
    }

    /// The original stretched over the film's frame, for previews rendered at another size.
    private static func fitted(_ original: CIImage, to extent: CGRect) -> CIImage {
        guard original.extent != extent, original.extent.width > 0, original.extent.height > 0 else { return original }
        return original.transformed(by: CGAffineTransform(scaleX: extent.width / original.extent.width,
                                                          y: extent.height / original.extent.height))
    }
}

/// base × film / film without grain, per channel, on float tiles; 1 where the grain-free film is at or below
/// the floor, and clamped to `Blend.ratioRange`.
private final class GrainRatioKernel: CIImageProcessorKernel {
    override class var outputFormat: CIFormat { .RGBAf }
    override class func formatForInput(at input: Int32) -> CIFormat { .RGBAf }

    override class func process(with inputs: [CIImageProcessorInput]?, arguments: [String: Any]?,
                                 output: CIImageProcessorOutput) throws {
        guard let inputs, inputs.count == 3, let floor = arguments?["floor"] as? Double else { return }
        let lowest = SIMD4<Float>(repeating: Float(floor))
        let (low, high) = (SIMD4<Float>(repeating: Blend.ratioRange.lowerBound), SIMD4<Float>(repeating: Blend.ratioRange.upperBound))
        let width = Int(output.region.width), height = Int(output.region.height)
        for row in 0..<height {
            // The default region of interest gives each input the output's region. One SIMD4 per RGBA pixel.
            let out = (output.baseAddress + row * output.bytesPerRow).assumingMemoryBound(to: SIMD4<Float>.self)
            let base = (inputs[0].baseAddress + row * inputs[0].bytesPerRow).assumingMemoryBound(to: SIMD4<Float>.self)
            let film = (inputs[1].baseAddress + row * inputs[1].bytesPerRow).assumingMemoryBound(to: SIMD4<Float>.self)
            let bare = (inputs[2].baseAddress + row * inputs[2].bytesPerRow).assumingMemoryBound(to: SIMD4<Float>.self)
            for x in 0..<width {
                var ratio = (film[x] / bare[x]).clamped(lowerBound: low, upperBound: high)
                ratio.replace(with: 1, where: bare[x] .<= lowest)
                var pixel = base[x] * ratio
                pixel.w = 1
                out[x] = pixel
            }
        }
    }
}
