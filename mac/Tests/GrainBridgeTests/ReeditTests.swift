import CoreGraphics
import Foundation
import ImageIO
import XCTest
@testable import GrainBridge

/// A handed TIFF written, opened again and given another look, against the real helper and without a host.
@MainActor
final class ReeditTests: XCTestCase {
    private let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../..").standardized
    private var directory: URL!
    private var defaults: UserDefaults!
    private static let suiteName = "grain-bridge-reedit-tests"

    override func setUpWithError() throws {
        let helper = repo.appendingPathComponent("vendor/negs/target/release/spektrafilm-native")
        try XCTSkipUnless(FileManager.default.isExecutableFile(atPath: helper.path), "helper not built")
        setenv("GRAINBRIDGE_HELPER", helper.path, 1)
        setenv("GRAINBRIDGE_DATA", repo.appendingPathComponent("vendor/negs/data").path, 1)
        defaults = UserDefaults(suiteName: Self.suiteName)
        defaults.removePersistentDomain(forName: Self.suiteName)
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("reedit-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let directory { try? FileManager.default.removeItem(at: directory) }
        defaults?.removePersistentDomain(forName: Self.suiteName)
    }

    func testReeditRestoresTheLookAndReplacesTheFilmInsteadOfStackingIt() async throws {
        let records = RenderRecords(file: directory.appendingPathComponent("records/renders.json"))
        let model = BridgeModel(defaults: defaults, records: records)
        model.isCaptureOneRunning = { false }
        await model.start()
        defer { model.stop() }
        let catalog = try XCTUnwrap(model.catalog)
        let filmA = BridgeModel.defaultFilm
        let filmB = try XCTUnwrap(catalog.films.first { $0.id != filmA && !$0.isBW && $0.name.contains("Gold") }?.id
                                  ?? catalog.films.first { $0.id != filmA && !$0.isBW }?.id)

        let target = directory.appendingPathComponent("photo-Edit.tif")
        try writeProPhotoTIFF(to: target)
        let reference = directory.appendingPathComponent("reference.tif")
        try FileManager.default.copyItem(at: target, to: reference)

        // First look, as Edit In hands it over.
        model.look = Look(film: filmA)
        model.look.grainActive = false
        await model.openHandedFile(target)
        XCTAssertNil(model.errorMessage)
        XCTAssertEqual(model.image?.handedTIFF?.isWritable, true)
        await model.apply()
        XCTAssertNil(model.errorMessage)
        let record = try XCTUnwrap(records.all().last)
        XCTAssertEqual(HandedMetadata.renderID(of: target), record.id)
        let preFilm = try XCTUnwrap(record.preFilm)
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: preFilm)), try Data(contentsOf: reference), "the photo as handed over")
        let afterA = directory.appendingPathComponent("after-a.tif")
        try FileManager.default.copyItem(at: target, to: afterA)

        // Opened again (Edit Original): look restored, developed from the pre-film copy, writable.
        model.look = Look(film: filmB)
        await model.openHandedFile(target)
        XCTAssertNil(model.errorMessage)
        XCTAssertEqual(model.look.film, filmA)
        XCTAssertEqual(model.image?.input.path, preFilm)
        XCTAssertEqual(model.image?.handedTIFF?.isWritable, true)
        XCTAssertEqual(model.image?.handedTIFF?.changedSinceWritten, false)

        model.look = Look(film: filmB)
        model.look.grainActive = false
        await model.lookChanged()
        await model.apply()
        XCTAssertNil(model.errorMessage)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: records.preFilmFolder.path).count, 1,
                       "a re-edit reuses the pre-film copy")

        // B on the untouched photo, for comparison. Opened on A like the re-edit, since the exposure is metered
        // once, with the film shown at open.
        let fresh = directory.appendingPathComponent("fresh-Edit.tif")
        try FileManager.default.copyItem(at: reference, to: fresh)
        model.look = Look(film: filmA)
        model.look.grainActive = false
        await model.openHandedFile(fresh)
        model.look = Look(film: filmB)
        model.look.grainActive = false
        await model.lookChanged()
        await model.apply()
        XCTAssertNil(model.errorMessage)
        // Glare can vary slightly per render (CLAUDE.md), so a tolerance. Measured 2026-12-01 at 600×400: repeat
        // renders 0, B on A's result (film on film) 0.017, A against B 0.006.
        XCTAssertLessThan(try meanDifference(target, fresh), 0.001)
        XCTAssertGreaterThan(try meanDifference(afterA, fresh), 0.003, "the tolerance tells two looks apart")

        // Something changed the file since: Apply asks first and leaves it alone until confirmed.
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -60)], ofItemAtPath: target.path)
        await model.openHandedFile(target)
        XCTAssertEqual(model.image?.handedTIFF?.changedSinceWritten, true)
        let before = try Data(contentsOf: target)
        await model.apply()
        XCTAssertTrue(model.isConfirmingReplace)
        XCTAssertEqual(try Data(contentsOf: target), before)
        await model.apply(confirmed: true)
        XCTAssertNil(model.errorMessage)
        let written = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: target.path)[.modificationDate] as? Date)
        XCTAssertGreaterThan(written, Date(timeIntervalSinceNow: -30), "replaced after confirming")
    }

    /// Two photos handed over at once become a batch; one look goes on both, each written into its own file.
    func testSeveralPhotosHandedOverAtOnceBecomeABatch() async throws {
        let records = RenderRecords(file: directory.appendingPathComponent("records/renders.json"))
        let model = BridgeModel(defaults: defaults, records: records)
        model.isCaptureOneRunning = { false }
        await model.start()
        defer { model.stop() }
        let files = try ["one-Edit.tif", "two-Edit.tif"].map { name in
            let url = directory.appendingPathComponent(name)
            try writeProPhotoTIFF(to: url)
            return url
        }
        async let first: Void = model.openHandedFile(files[0])
        async let second: Void = model.openHandedFile(files[1])
        _ = await (first, second)
        XCTAssertTrue(model.isShowingBatch)
        // Two concurrent opens arrive in either order.
        XCTAssertEqual(Set(model.batch.map(\.id)), Set(files.map(\.path)))
        XCTAssertEqual(model.image?.handedTIFF?.target.path, model.batch.first?.id, "the first photo opens for choosing the look")

        var look = Look(film: BridgeModel.defaultFilm)
        look.grainActive = false
        await model.runBatch(look: look, policy: .perImage, only: Set(model.batch.map(\.id)))
        for item in model.batch {
            if case .done = item.state { continue }
            XCTFail("\(item.name): \(item.state)")
        }
        for file in files { XCTAssertNotNil(HandedMetadata.renderID(of: file), "\(file.lastPathComponent) was written") }
    }

    /// 600×400, 16-bit ProPhoto, a colour gradient: what Edit In hands over, small.
    private func writeProPhotoTIFF(to url: URL) throws {
        let width = 600, height = 400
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

    /// Mean absolute difference of two same-sized images, 0 to 1, after drawing both into one 8-bit sRGB buffer.
    private func meanDifference(_ a: URL, _ b: URL) throws -> Double {
        func pixels(_ url: URL) throws -> [UInt8] {
            let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil)), 0, nil))
            var buffer = [UInt8](repeating: 0, count: image.width * image.height * 4)
            let context = try XCTUnwrap(CGContext(data: &buffer, width: image.width, height: image.height, bitsPerComponent: 8,
                                                  bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return buffer
        }
        let (first, second) = (try pixels(a), try pixels(b))
        XCTAssertEqual(first.count, second.count)
        let total = zip(first, second).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }
        return Double(total) / Double(first.count) / 255
    }
}
