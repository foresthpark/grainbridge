import CoreImage
import Foundation
import ImageIO
import XCTest
@testable import GrainBridge

final class BlendTests: XCTestCase {
    private let linear = CGColorSpace(name: CGColorSpace.linearSRGB)!
    private let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
    private let context = CIContext()

    /// A 2×2 grey of `value` in linear light.
    private func grey(_ value: Double) -> CIImage {
        CIImage(color: CIColor(red: value, green: value, blue: value, alpha: 1, colorSpace: linear)!)
            .cropped(to: CGRect(x: 0, y: 0, width: 2, height: 2))
    }

    /// The red channel of the first pixel in `space` (linear unless told otherwise).
    private func value(_ image: CIImage, in space: CGColorSpace? = nil) -> Double {
        var pixel = [Float](repeating: 0, count: 4)
        context.render(image, toBitmap: &pixel, rowBytes: 16, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                       format: .RGBAf, colorSpace: space ?? linear)
        return Double(pixel[0])
    }

    func testPlainHalfIsLinearMix() {
        let mixed = Blend.plain(film: grey(1), original: grey(0), strength: 0.5)
        XCTAssertEqual(value(mixed), 0.5, accuracy: 1e-3)
        XCTAssertEqual(value(mixed, in: srgb), 0.735, accuracy: 2e-3, "a mix of encoded values would give 0.5")
    }

    func testPlainEnds() {
        XCTAssertEqual(value(Blend.plain(film: grey(0.8), original: grey(0.2), strength: 1)), 0.8, accuracy: 1e-4)
        XCTAssertEqual(value(Blend.plain(film: grey(0.8), original: grey(0.2), strength: 0)), 0.2, accuracy: 1e-4)
    }

    func testKeepingGrainAtZeroIsOriginalTimesGrain() throws {
        let result = try Blend.keepingGrain(film: grey(0.55), filmWithoutGrain: grey(0.5), original: grey(0.2), strength: 0)
        XCTAssertEqual(value(result), 0.22, accuracy: 1e-3)
    }

    func testKeepingGrainAtOneIsFilm() throws {
        let result = try Blend.keepingGrain(film: grey(0.55), filmWithoutGrain: grey(0.5), original: grey(0.2), strength: 1)
        XCTAssertEqual(value(result), 0.55, accuracy: 1e-3)
    }

    func testZeroDenominatorKeepsMix() throws {
        let result = try Blend.keepingGrain(film: grey(0), filmWithoutGrain: grey(0), original: grey(0.3), strength: 0.5)
        XCTAssertEqual(value(result), 0.15, accuracy: 1e-3)
    }

    /// Review fix 3: saturated ProPhoto colours go negative in Core Image's working space; the grain ratio
    /// must not blow up where the grain-free film is near zero or below.
    func testRatioStaysBoundedForNegativeChannels() throws {
        let negative = grey(0).applyingFilter("CIColorMatrix", parameters: ["inputBiasVector": CIVector(x: -0.0009, y: -0.0009, z: -0.0009, w: 0)])
        let result = try Blend.keepingGrain(film: grey(0.01), filmWithoutGrain: negative, original: grey(0.3), strength: 0.5)
        let red = value(result)
        XCTAssertTrue(red.isFinite)
        XCTAssertLessThanOrEqual(abs(red), 0.3, "no larger than the inputs it mixes")
    }

    /// Review fix 4: Apply's 16-bit output keeps 16-bit precision (the default context works in half floats).
    func testWriteTIFFKeepsSixteenBitPrecision() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("blend-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let reference = try writeReference(directory.appendingPathComponent("ref.tif"), bits: 16, space: CGColorSpace.linearSRGB)
        let output = directory.appendingPathComponent("out.tif")
        try Blend.writeTIFF(grey(0.7071), to: output, colorSpaceOf: reference, bitDepth: 16)
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(try XCTUnwrap(CGImageSourceCreateWithURL(output as CFURL, nil)), 0, nil))
        let raw = try XCTUnwrap(image.dataProvider?.data) as Data
        let first = Double(UInt16(raw[0]) | UInt16(raw[1]) << 8) / 65535
        XCTAssertEqual(first, 0.7071, accuracy: 3e-5, "half floats are only good to about 2.5e-4 here")
    }

    /// The result goes back into the host's TIFF in its own colour space and bit depth.
    func testWriteTIFFKeepsDepthAndSpace() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("blend-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        for (bits, space) in [(16, CGColorSpace.rommrgb), (8, CGColorSpace.adobeRGB1998)] {
            let reference = try writeReference(directory.appendingPathComponent("ref-\(bits).tif"), bits: bits, space: space)
            let output = directory.appendingPathComponent("out-\(bits).tif")
            try Blend.writeTIFF(grey(0.5), to: output, colorSpaceOf: reference, bitDepth: bits)
            let source = try XCTUnwrap(CGImageSourceCreateWithURL(output as CFURL, nil))
            let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
            XCTAssertEqual(image.bitsPerComponent, bits)
            XCTAssertEqual(try samplesPerPixel(output), 3, "RGB only: ImageIO keeps a skipped fourth channel")
            XCTAssertEqual(image.colorSpace?.name, space)
            XCTAssertNoThrow(try HandedTIFF.open(output), "no alpha, so a re-edit can open it again")
        }
    }

    /// SamplesPerPixel (tag 277) from a TIFF's first IFD; ImageIO's decoded image may add a channel.
    private func samplesPerPixel(_ url: URL) throws -> Int {
        let data = try Data(contentsOf: url)
        let isLittle = data.prefix(2) == Data("II".utf8)
        func u16(_ at: Int) -> Int { isLittle ? Int(data[at]) | Int(data[at + 1]) << 8 : Int(data[at]) << 8 | Int(data[at + 1]) }
        func u32(_ at: Int) -> Int { isLittle ? u16(at) | u16(at + 2) << 16 : u16(at) << 16 | u16(at + 2) }
        let ifd = u32(4)
        for entry in 0..<u16(ifd) where u16(ifd + 2 + entry * 12) == 277 { return u16(ifd + 2 + entry * 12 + 8) }
        return 1
    }

    private func writeReference(_ url: URL, bits: Int, space: CFString) throws -> URL {
        let width = 2, height = 2, bytes = bits / 8
        var info = CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue)
        if bits == 16 { info.insert(.byteOrder16Little) }
        let data = Data(repeating: 0x40, count: width * height * 3 * bytes)
        let image = try XCTUnwrap(CGImage(width: width, height: height, bitsPerComponent: bits, bitsPerPixel: bits * 3,
                                          bytesPerRow: width * 3 * bytes, space: try XCTUnwrap(CGColorSpace(name: space)),
                                          bitmapInfo: info, provider: try XCTUnwrap(CGDataProvider(data: data as CFData)),
                                          decode: nil, shouldInterpolate: false, intent: .defaultIntent))
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, "public.tiff" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return url
    }
}
