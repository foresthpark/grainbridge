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
    /// Opens a fresh handed TIFF with `look` and applies it, returning the target and a copy of it as handed over.
    private func applyHanded(_ model: BridgeModel, look: Look, name: String) async throws -> (target: URL, original: URL) {
        let target = directory.appendingPathComponent("\(name)-Edit.tif")
        try writeProPhotoTIFF(to: target)
        let original = directory.appendingPathComponent("\(name)-original.tif")
        try FileManager.default.copyItem(at: target, to: original)
        model.look = look
        await model.openHandedFile(target)
        XCTAssertNil(model.errorMessage)
        await model.apply()
        XCTAssertNil(model.errorMessage)
        return (target, original)
    }

    private func startedModel() async -> BridgeModel {
        let model = BridgeModel(defaults: defaults, records: RenderRecords(file: directory.appendingPathComponent("records/renders.json")))
        model.isCaptureOneRunning = { false }
        await model.start()
        return model
    }

    /// Full strength is today's Apply: no blend runs.
    func testFullStrengthSkipsTheBlend() async throws {
        let model = await startedModel()
        defer { model.stop() }
        var look = Look(film: BridgeModel.defaultFilm)
        look.strength = 1
        _ = try await applyHanded(model, look: look, name: "full")
        XCTAssertNil(model.timings["Apply strength blend"])
    }

    /// Strength 0 without grain gives back the photo as handed over.
    func testZeroStrengthWithoutGrainIsTheOriginal() async throws {
        let model = await startedModel()
        defer { model.stop() }
        var look = Look(film: BridgeModel.defaultFilm)
        look.grainActive = false
        look.strength = 0
        let (target, original) = try await applyHanded(model, look: look, name: "zero")
        XCTAssertNotNil(model.timings["Apply strength blend"])
        XCTAssertLessThan(try meanDifference(target, original), 1.0 / 255)
    }

    /// Without grain there is nothing to keep, so no grain-free render runs.
    func testGrainOffNeedsOneRender() async throws {
        let model = await startedModel()
        defer { model.stop() }
        var look = Look(film: BridgeModel.defaultFilm)
        look.grainActive = false
        look.strength = 0.5
        _ = try await applyHanded(model, look: look, name: "nograin")
        XCTAssertNotNil(model.timings["Apply strength blend"])
        XCTAssertNil(model.timings["Apply grain-free render"])
    }

    /// With grain on, a grain-free render carries the mix and the result is still a readable handed TIFF.
    func testHalfStrengthWithGrainKeepsAReadableTIFF() async throws {
        let model = await startedModel()
        defer { model.stop() }
        var look = Look(film: BridgeModel.defaultFilm)
        look.strength = 0.5
        let (target, original) = try await applyHanded(model, look: look, name: "half")
        XCTAssertNotNil(model.timings["Apply grain-free render"])
        XCTAssertNoThrow(try HandedTIFF.open(target))
        XCTAssertGreaterThan(try meanDifference(target, original), 1.0 / 255, "the film is in it")
    }

    private func openedHanded(_ model: BridgeModel, look: Look, width: Int = 600, height: Int = 400) async throws {
        let target = directory.appendingPathComponent("preview-\(UUID().uuidString)-Edit.tif")
        try writeProPhotoTIFF(to: target, width: width, height: height)
        model.look = look
        await model.openHandedFile(target)
        XCTAssertNil(model.errorMessage)
    }

    func testDisplayedPreviewIsPreviewAtFullStrength() async throws {
        let model = await startedModel()
        defer { model.stop() }
        try await openedHanded(model, look: Look(film: BridgeModel.defaultFilm))
        XCTAssertNotNil(model.preview)
        XCTAssertTrue(model.displayedPreview === model.preview)
    }

    /// Moving strength alone blends what is on screen; letting go renders one grain-free preview, once.
    func testStrengthRendersOnlyTheGrainFreePreview() async throws {
        let model = await startedModel()
        defer { model.stop() }
        try await openedHanded(model, look: Look(film: BridgeModel.defaultFilm))
        model.timings["Preview settled"] = nil
        model.look.strength = 0.5
        await model.lookChanged(isDragging: true)
        XCTAssertNil(model.previewWithoutGrain, "nothing renders while dragging strength")
        await model.lookChanged()
        XCTAssertNil(model.timings["Preview settled"], "the film preview did not change")
        XCTAssertNotNil(model.previewWithoutGrain)
        XCTAssertFalse(model.displayedPreview === model.preview)
        model.timings["Preview without grain"] = nil
        await model.lookChanged()
        XCTAssertNil(model.timings["Preview without grain"], "rendered once")
    }

    func testNoGrainFreePreviewWithGrainOff() async throws {
        let model = await startedModel()
        defer { model.stop() }
        var look = Look(film: BridgeModel.defaultFilm)
        look.grainActive = false
        look.strength = 0.5
        try await openedHanded(model, look: look)
        await model.lookChanged()
        XCTAssertNil(model.previewWithoutGrain)
        XCTAssertFalse(model.displayedPreview === model.preview, "still a plain blend")
    }

    /// Review fix 1: a look changed while a preview renders is not marked as the one on screen.
    func testSettledPreviewIsTheLookThatRendered() async throws {
        let model = await startedModel()
        defer { model.stop() }
        try await openedHanded(model, look: Look(film: BridgeModel.defaultFilm))
        model.look.exposureEV = 0.5
        let change = Task { await model.lookChanged() }
        for _ in 0..<5 { await Task.yield() }
        model.look.exposureEV = 1.0
        await change.value
        XCTAssertNotEqual(model.settledPreviewLook?.exposureEV, 1.0, "the 1.0 look never rendered")
        await model.lookChanged()
        XCTAssertEqual(model.settledPreviewLook?.exposureEV, 1.0, "so the next change renders it")
    }

    /// Review fix 2: Apply blends at the strength it started with, whatever the slider does meanwhile.
    func testApplyUsesTheStrengthItStartedWith() async throws {
        let model = await startedModel()
        defer { model.stop() }
        var look = Look(film: BridgeModel.defaultFilm)
        look.grainActive = false
        look.strength = 0.5
        let target = directory.appendingPathComponent("drift-Edit.tif")
        try writeProPhotoTIFF(to: target)
        model.look = look
        await model.openHandedFile(target)
        let apply = Task { await model.apply() }
        for _ in 0..<5 { await Task.yield() }
        model.look.strength = 1
        await apply.value
        XCTAssertNil(model.errorMessage)
        XCTAssertNotNil(model.timings["Apply strength blend"])
    }

    /// Review fix 5: the blended preview is made once per change, not on every read.
    func testDisplayedPreviewIsCached() async throws {
        let model = await startedModel()
        defer { model.stop() }
        var look = Look(film: BridgeModel.defaultFilm)
        look.strength = 0.5
        try await openedHanded(model, look: look)
        XCTAssertTrue(model.displayedPreview === model.displayedPreview)
    }

    /// Review fix 6: opening with a saved strength shows the exact blend straight away; so does a zoom change.
    func testOpenAndZoomRenderTheGrainFreePreview() async throws {
        let model = await startedModel()
        defer { model.stop() }
        var look = Look(film: BridgeModel.defaultFilm)
        look.strength = 0.5
        try await openedHanded(model, look: look)
        XCTAssertNotNil(model.previewWithoutGrain)
        await model.setZoom(2)
        XCTAssertEqual(model.previewWithoutGrain?.width, model.preview?.width)
    }

    /// Thumbnails follow strength when it settles, blended once into a cache the stock list reads.
    func testBlendedThumbnailsFollowStrengthOnRelease() async throws {
        let model = await startedModel()
        defer { model.stop() }
        try await openedHanded(model, look: Look(film: BridgeModel.defaultFilm))
        XCTAssertTrue(model.blendedThumbnails.isEmpty)
        model.look.strength = 0.5
        await model.lookChanged(isDragging: true)
        XCTAssertTrue(model.blendedThumbnails.isEmpty, "not while dragging")
        await model.lookChanged()
        XCTAssertEqual(Set(model.blendedThumbnails.keys), Set(model.thumbnails.keys))
        let film = BridgeModel.defaultFilm
        XCTAssertTrue(model.blendedThumbnails[film] === model.blendedThumbnails[film], "stored, not recomputed")
        model.look.strength = nil
        await model.lookChanged()
        XCTAssertTrue(model.blendedThumbnails.isEmpty)
    }

    /// While strength drags, the quick blend runs at drag size; letting go shows the full-size result.
    func testStrengthDragBlendsAtDragSize() async throws {
        let model = await startedModel()
        defer { model.stop() }
        try await openedHanded(model, look: Look(film: BridgeModel.defaultFilm), width: 3000, height: 2000)
        let full = try XCTUnwrap(model.preview)
        XCTAssertGreaterThan(full.width, Int(BridgeModel.dragLongEdge))
        model.look.strength = 0.5
        await model.lookChanged(isDragging: true)
        let dragged = try XCTUnwrap(model.displayedPreview)
        XCTAssertLessThanOrEqual(max(dragged.width, dragged.height), Int(BridgeModel.dragLongEdge))
        await model.lookChanged()
        XCTAssertEqual(model.displayedPreview?.width, full.width)
    }

    /// Strength applies only to a TIFF a host handed over.
    func testStrengthOnlyForHandedTIFFs() async throws {
        let model = await startedModel()
        defer { model.stop() }
        model.look.strength = 0.5
        XCTAssertEqual(model.effectiveStrength, 1, "no image")
        let target = directory.appendingPathComponent("handed-Edit.tif")
        try writeProPhotoTIFF(to: target)
        await model.openHandedFile(target)
        XCTAssertEqual(model.effectiveStrength, 0.5)
    }

    private func writeProPhotoTIFF(to url: URL, width: Int = 600, height: Int = 400) throws {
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
