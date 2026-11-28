import CoreGraphics
import Foundation
import ImageIO
import XCTest
@testable import GrainBridge

final class LoupeTests: XCTestCase {
    /// The crop the helper renders must be the export's own 16-bit pixels, uncompressed, and inside the frame.
    func testCutKeepsSixteenBitPixelsAndStaysInside() throws {
        let width = 1000, height = 800
        var pixels = [UInt16](repeating: 0, count: width * height * 4)
        for y in 0..<height { for x in 0..<width { pixels[(y * width + x) * 4] = UInt16(x * 60 + y) } }
        let source = try XCTUnwrap(CGImage(width: width, height: height, bitsPerComponent: 16, bitsPerPixel: 64, bytesPerRow: width * 8,
                                           space: CGColorSpace(name: CGColorSpace.genericRGBLinear)!,
                                           bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder16Little.rawValue),
                                           provider: CGDataProvider(data: Data(bytes: pixels, count: pixels.count * 2) as CFData)!,
                                           decode: nil, shouldInterpolate: false, intent: .defaultIntent))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("loupe-test-\(UUID().uuidString).tif")
        defer { try? FileManager.default.removeItem(at: url) }

        let rect = try Loupe.cut(source, around: CGPoint(x: 0, y: 1), to: url)
        XCTAssertEqual(rect, CGRect(x: 0, y: height - Loupe.side, width: Loupe.side, height: Loupe.side))

        let file = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(file, 0, nil) as? [CFString: Any])
        let tiff = try XCTUnwrap(properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any])
        XCTAssertEqual(tiff[kCGImagePropertyTIFFCompression] as? Int, 1, "uncompressed")
        let crop = try XCTUnwrap(CGImageSourceCreateImageAtIndex(file, 0, nil))
        XCTAssertEqual(crop.width, Loupe.side)
        XCTAssertEqual(crop.bitsPerComponent, 16)

        // The first red sample of the crop is the source pixel at its top left.
        let data = try XCTUnwrap(crop.dataProvider?.data as Data?)
        let first = data.withUnsafeBytes { $0.load(as: UInt16.self) }
        let expected = UInt16(Int(rect.minX) * 60 + Int(rect.minY))
        XCTAssertEqual(crop.bitmapInfo.contains(.byteOrder16Big) ? first.byteSwapped : first, expected)
    }
}
