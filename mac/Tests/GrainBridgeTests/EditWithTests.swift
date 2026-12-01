import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import GrainBridge

/// A host's Edit With or Edit In TIFF, without the host: what opens, in which colour space, and the swap back.
@MainActor
final class EditWithTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("edit-with-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let directory { try? FileManager.default.removeItem(at: directory) }
    }

    private func file(_ name: String, _ text: String = "x") throws -> URL {
        let url = directory.appendingPathComponent(name)
        try Data(text.utf8).write(to: url)
        return url
    }

    /// A finished result where Apply writes it: the staging file beside the target.
    private func staged(_ text: String, beside target: URL) throws -> URL {
        let url = stagingFile(beside: target)
        try Data(text.utf8).write(to: url)
        return url
    }

    /// A 4×2 TIFF like a host's: RGB at `bits`, tagged with `space`.
    private func tiff(_ name: String, space: CFString = CGColorSpace.rommrgb, bits: Int = 16, alpha: Bool = false,
                      orientation: Int = 1, type: UTType = .tiff) throws -> URL {
        let url = directory.appendingPathComponent(name)
        let width = 4, height = 2, channels = alpha ? 4 : 3
        let bytes = bits / 8
        let data = Data(repeating: 0x40, count: width * height * channels * bytes)
        var info = CGBitmapInfo(rawValue: (alpha ? CGImageAlphaInfo.premultipliedLast : CGImageAlphaInfo.none).rawValue)
        if bits == 16 { info.insert(.byteOrder16Little) }
        let image = try XCTUnwrap(CGImage(width: width, height: height, bitsPerComponent: bits,
                                          bitsPerPixel: bits * channels, bytesPerRow: width * channels * bytes,
                                          space: try XCTUnwrap(CGColorSpace(name: space)), bitmapInfo: info,
                                          provider: try XCTUnwrap(CGDataProvider(data: data as CFData)),
                                          decode: nil, shouldInterpolate: false, intent: .defaultIntent))
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, [kCGImagePropertyOrientation: orientation] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return url
    }

    func testOpensAHostTIFFInItsOwnColourSpace() throws {
        let prophoto = try HandedTIFF.open(try tiff("prophoto.tif"))
        XCTAssertEqual(prophoto.colorSpace, "ProPhoto RGB")
        XCTAssertEqual(prophoto.bitDepth, 16)
        XCTAssertTrue(prophoto.isWritable, "a TIFF made moments ago is the host's hand-over")
        XCTAssertEqual(try HandedTIFF.open(try tiff("adobe.tif", space: CGColorSpace.adobeRGB1998, bits: 8)).colorSpace, "Adobe RGB (1998)")
        XCTAssertEqual(try HandedTIFF.open(try tiff("srgb.tif", space: CGColorSpace.sRGB)).colorSpace, "sRGB")
        XCTAssertEqual(HandedTIFF.colorSpace(profile: "sRGB Color Space Profile"), "sRGB", "Capture One's own sRGB")
        XCTAssertNil(HandedTIFF.colorSpace(profile: "Display P3"))
    }

    func testAnOldTIFFOpensForViewingOnly() throws {
        let url = try tiff("master.tif")
        let later = Date().addingTimeInterval(HandedTIFF.freshWindow + 1)
        let handed = try HandedTIFF.open(url, now: later)
        XCTAssertFalse(handed.isWritable)
        XCTAssertThrowsError(try handed.commit(try staged("film", beside: url)))
        XCTAssertNotEqual(try Data(contentsOf: url), Data("film".utf8), "a master is never written")
    }

    func testRejectsTIFFsTheFilmCannotUse() throws {
        XCTAssertThrowsError(try HandedTIFF.open(try tiff("photo.tif", type: .jpeg)), "a JPEG renamed .tif")
        XCTAssertThrowsError(try HandedTIFF.open(try tiff("alpha.tif", alpha: true)))
        XCTAssertThrowsError(try HandedTIFF.open(try tiff("rotated.tif", orientation: 6)))
        XCTAssertThrowsError(try HandedTIFF.open(try tiff("p3.tif", space: CGColorSpace.displayP3)))
        XCTAssertThrowsError(try HandedTIFF.open(try file("empty.tif")))
    }

    /// The result replaces the host's file in one rename, leaves no staging file and touches no neighbour.
    func testReplaceSwapsTheFileInAndAllowsAnotherApply() throws {
        let target = try tiff("photo.tif")
        let neighbour = try file("photo.tif.partial", "someone else's")
        var handed = try HandedTIFF.open(target)
        handed.revision = try handed.commit(try staged("film A", beside: target))
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "film A")
        handed.revision = try handed.commit(try staged("film B, longer", beside: target))
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "film B, longer")
        XCTAssertEqual(try String(contentsOf: neighbour, encoding: .utf8), "someone else's")
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: directory.path).filter { $0.hasPrefix(".") }
        XCTAssertEqual(leftovers, [], "a committed staging file is renamed away")
    }

    func testRefusesWhenTheHostChangedTheFile() throws {
        let target = try tiff("photo.tif")
        let handed = try HandedTIFF.open(target)
        try Data("the host wrote metadata".utf8).write(to: target)
        XCTAssertThrowsError(try handed.commit(try staged("film", beside: target)))
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "the host wrote metadata")
    }

    func testOpenWithDuringApplyWaitsForPlacementAndUsesHandedFile() async throws {
        let records = RenderRecords(file: directory.appendingPathComponent("records.json"))
        let model = BridgeModel(records: records)
        let second = try file("second.tif")
        try records.add(RenderRecord(output: second.path, source: "/photos/second.cr3", sourceVariant: "second",
                                     look: Look(film: BridgeModel.defaultFilm), lockedEV: 0, cropFraction: 1,
                                     engine: RenderRecords.currentEngine, created: Date()))
        model.isApplying = true
        let opening = Task { await model.openHandedFile(second) }
        await Task.yield()
        model.isPlacing = true
        model.isApplying = false
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertNil(model.status)
        model.isPlacing = false
        await opening.value
        XCTAssertTrue(model.status?.contains("second.cr3") == true)
    }
}

/// The host's metadata onto the helper's result, with the helper's pixels and profile untouched.
final class HandedMetadataTests: XCTestCase {
    func testCopiesTheHostsMetadataButNotItsDevelopSettings() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("metadata-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.rommrgb))

        func write(_ name: String, fill: UInt8, metadata: CGImageMetadata?, dpi: Int) throws -> URL {
            let url = directory.appendingPathComponent(name)
            var bytes = [UInt8](repeating: fill, count: 4 * 2 * 3 * 2)
            bytes[0] = 0x12; bytes[7] = 0xEE // asymmetric, so a flip or a channel swap shows
            let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue).union(.byteOrder16Little)
            let image = try XCTUnwrap(CGImage(width: 4, height: 2, bitsPerComponent: 16, bitsPerPixel: 48, bytesPerRow: 24,
                                              space: space, bitmapInfo: info,
                                              provider: try XCTUnwrap(CGDataProvider(data: Data(bytes) as CFData)),
                                              decode: nil, shouldInterpolate: false, intent: .defaultIntent))
            let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, "public.tiff" as CFString, 1, nil))
            let options = [kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi] as CFDictionary
            if let metadata { CGImageDestinationAddImageAndMetadata(destination, image, metadata, options) }
            else { CGImageDestinationAddImage(destination, image, options) }
            XCTAssertTrue(CGImageDestinationFinalize(destination))
            return url
        }

        let hostMetadata = CGImageMetadataCreateMutable()
        XCTAssertTrue(CGImageMetadataSetValueWithPath(hostMetadata, nil, "xmp:Rating" as CFString, 4 as CFNumber))
        XCTAssertTrue(CGImageMetadataSetValueWithPath(hostMetadata, nil, "dc:subject" as CFString, ["harbour", "dusk"] as CFArray))
        XCTAssertTrue(CGImageMetadataRegisterNamespaceForPrefix(hostMetadata, "http://ns.adobe.com/camera-raw-settings/1.0/" as CFString, "crs" as CFString, nil))
        XCTAssertTrue(CGImageMetadataSetValueWithPath(hostMetadata, nil, "crs:Exposure2012" as CFString, "+1.00" as CFString))
        let snapshot = try write("host.tif", fill: 0x30, metadata: hostMetadata, dpi: 300)
        let rendered = try write("rendered.tif", fill: 0x90, metadata: nil, dpi: 72)
        let output = directory.appendingPathComponent("output.tif")

        try HandedMetadata.copy(from: snapshot, onto: rendered, to: output)

        let result = try XCTUnwrap(CGImageSourceCreateWithURL(output as CFURL, nil))
        let metadata = try XCTUnwrap(CGImageSourceCopyMetadataAtIndex(result, 0, nil))
        XCTAssertEqual(CGImageMetadataCopyStringValueWithPath(metadata, nil, "xmp:Rating" as CFString) as String?, "4")
        let subject = CGImageMetadataCopyTagWithPath(metadata, nil, "dc:subject" as CFString).flatMap { CGImageMetadataTagCopyValue($0) } as? [CGImageMetadataTag]
        XCTAssertEqual(subject?.compactMap { CGImageMetadataTagCopyValue($0) as? String }, ["harbour", "dusk"])
        XCTAssertNil(CGImageMetadataCopyTagWithPath(metadata, nil, "crs:Exposure2012" as CFString), "Lightroom's sliders stay behind")
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(result, 0, nil) as? [CFString: Any])
        XCTAssertEqual(properties[kCGImagePropertyDPIWidth] as? Int, 300)
        XCTAssertEqual(properties[kCGImagePropertyDepth] as? Int, 16)

        // Pixels and profile are the helper's, byte for byte.
        func decoded(_ url: URL) throws -> (Data, Data?) {
            let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil)), 0, nil))
            return (try XCTUnwrap(image.dataProvider?.data) as Data, image.colorSpace?.copyICCData() as Data?)
        }
        let (expectedPixels, expectedProfile) = try decoded(rendered)
        let (pixels, profile) = try decoded(output)
        XCTAssertEqual(pixels, expectedPixels)
        XCTAssertEqual(profile, expectedProfile)
    }
}
