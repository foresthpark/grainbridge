import CoreGraphics
import Foundation
import ImageIO
import XCTest
@testable import GrainBridge

/// Tests that open a photo the way Edit With and Edit In hand one over, against the real helper.
/// A conforming test case creates `directory` and `defaults` in its setUp.
@MainActor
protocol HandedPhotoTests: AnyObject {
    var directory: URL! { get }
    var defaults: UserDefaults! { get }
}

/// The helper, a scratch folder and an emptied defaults suite for a HandedPhotoTests case; skips when the helper
/// is not built.
func handedTestEnvironment(suiteName: String) throws -> (directory: URL, defaults: UserDefaults) {
    let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../..").standardized
    let helper = repo.appendingPathComponent("vendor/negs/target/release/spektrafilm-native")
    try XCTSkipUnless(FileManager.default.isExecutableFile(atPath: helper.path), "helper not built")
    setenv("GRAINBRIDGE_HELPER", helper.path, 1)
    setenv("GRAINBRIDGE_DATA", repo.appendingPathComponent("vendor/negs/data").path, 1)
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
    defaults.removePersistentDomain(forName: suiteName)
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("\(suiteName)-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return (directory, defaults)
}

extension HandedPhotoTests {
    func startedModel() async -> BridgeModel {
        let model = BridgeModel(defaults: defaults, records: RenderRecords(file: directory.appendingPathComponent("records/renders.json")))
        model.isCaptureOneRunning = { false }
        await model.start()
        return model
    }

    func openedHanded(_ model: BridgeModel, look: Look, width: Int = 600, height: Int = 400) async throws {
        let target = directory.appendingPathComponent("preview-\(UUID().uuidString)-Edit.tif")
        try writeProPhotoTIFF(to: target, width: width, height: height)
        model.look = look
        await model.openHandedFile(target)
        XCTAssertNil(model.errorMessage)
    }

    func writeProPhotoTIFF(to url: URL, width: Int = 600, height: Int = 400) throws {
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.rommrgb))
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 16, bytesPerRow: 0,
                                              space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
                                                  | CGBitmapInfo.byteOrder16Little.rawValue))
        let colors = [CGColor(red: 0.05, green: 0.1, blue: 0.3, alpha: 1), CGColor(red: 0.9, green: 0.7, blue: 0.5, alpha: 1)]
        let gradient = try XCTUnwrap(CGGradient(colorsSpace: space, colors: colors as CFArray, locations: nil))
        context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: width, y: height), options: [])
        // Redraw as three channels: ImageIO keeps a skipped fourth channel, and a handed TIFF must be RGB without one.
        let rgba = try XCTUnwrap(context.makeImage())
        let data = try XCTUnwrap(rgba.dataProvider?.data) as Data
        var rgb = Data(capacity: width * height * 6)
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            for row in 0..<height {
                let line = raw.baseAddress!.advanced(by: row * rgba.bytesPerRow)
                for x in 0..<width { rgb.append(UnsafeRawBufferPointer(start: line.advanced(by: x * 8), count: 6).bindMemory(to: UInt8.self)) }
            }
        }
        let image = try XCTUnwrap(CGImage(width: width, height: height, bitsPerComponent: 16, bitsPerPixel: 48,
                                          bytesPerRow: width * 6, space: space,
                                          bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue).union(.byteOrder16Little),
                                          provider: try XCTUnwrap(CGDataProvider(data: rgb as CFData)), decode: nil,
                                          shouldInterpolate: false, intent: .defaultIntent))
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, "public.tiff" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
    }
}
