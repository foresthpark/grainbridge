import CoreGraphics
import Foundation
import ImageIO
import XCTest
@testable import FilmBridge

@MainActor
final class BridgeModelTests: XCTestCase {
    private let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../..").standardized
    private var directory: URL!
    /// A fresh store per test, so a look saved by one run never leaks into the next.
    private var defaults: UserDefaults!

    override func setUpWithError() throws {
        let helper = repo.appendingPathComponent("vendor/negs/target/release/spektrafilm-native")
        try XCTSkipUnless(FileManager.default.isExecutableFile(atPath: helper.path), "helper not built")
        setenv("FILMBRIDGE_HELPER", helper.path, 1)
        setenv("FILMBRIDGE_DATA", repo.appendingPathComponent("vendor/negs/data").path, 1)
        defaults = UserDefaults(suiteName: "film-bridge-tests-\(UUID().uuidString)")
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("model-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let directory { try? FileManager.default.removeItem(at: directory) }
    }

    func testFrameNeedsExactSize() {
        XCTAssertNoThrow(try Frame.image(rgba: Data(count: 2 * 3 * 4), width: 2, height: 3))
        XCTAssertThrowsError(try Frame.image(rgba: Data(count: 10), width: 2, height: 3))
    }

    /// +1 EV doubles linear light: sRGB 128 (linear 0.216) becomes linear 0.432, sRGB about 176.
    func testExposedOriginalDoublesLinearLight() throws {
        let gray = try Frame.image(rgba: Data([128, 128, 128, 255]), width: 1, height: 1)
        let brighter = Frame.exposed(gray, ev: 1)
        let pixel = try XCTUnwrap(brighter.dataProvider?.data as Data?)
        XCTAssertEqual(Double(pixel[0]), 176, accuracy: 2)
    }

    func testStocksAreGroupedNegativeSlideCinema() async throws {
        let model = BridgeModel(defaults: defaults)
        await model.start()
        defer { model.stop() }
        let catalog = try XCTUnwrap(model.catalog)
        let groups = StockList.groups(catalog, query: "")
        XCTAssertEqual(groups.map(\.name), ["Negative", "Slide", "Cinema"])
        XCTAssertEqual(groups.flatMap(\.films).count, catalog.films.count, "every film is in one group")
        XCTAssertTrue(groups[1].films.contains { $0.id == "kodak_kodachrome_64" })
        XCTAssertTrue(groups[2].films.contains { $0.id == "kodak_vision3_500t" })
        XCTAssertEqual(StockList.groups(catalog, query: "portra").flatMap(\.films).map(\.id).sorted(),
                       catalog.films.filter { $0.name.localizedCaseInsensitiveContains("portra") }.map(\.id).sorted())
    }

    /// Open, preview and metering change against the real helper, without Capture One.
    func testOpenLocksEngineEVAndRendersPreview() async throws {
        let model = BridgeModel(defaults: defaults)
        await model.start()
        defer { model.stop() }
        XCTAssertNil(model.errorMessage)
        let export = directory.appendingPathComponent("photo.tif")
        try writeGradientTIFF(to: export, width: 3000, height: 2000)
        let selection = Selection(documentName: "test", isSession: true, capturesFolder: nil, imagePath: export,
                                  variantName: "photo", cropFraction: 1)

        try await model.open(export: export, selection: selection)
        let image = try XCTUnwrap(model.image)
        XCTAssertEqual(image.width, 3000)
        XCTAssertEqual(model.original?.width, 3000)
        XCTAssertEqual(try XCTUnwrap(model.preview).width, Int(BridgeModel.settledLongEdge), "settled preview is scaled to 2400 px")
        XCTAssertEqual(model.look.paper, "kodak_portra_endura")

        // The EV measured on the small metering frame equals the engine's full-size auto exposure.
        let fullSizeEV = try await autoExposureEV(export: export, model: model, metering: .subject)
        XCTAssertEqual(model.originalEV, fullSizeEV, accuracy: 1e-6)

        // Apply renders at the same exposure as the preview: locked EV plus the user's EV.
        model.look.exposureEV = 0.5
        let applyCommand = try model.applyRenderCommand(look: model.look, image: image)
        XCTAssertEqual(applyCommand["params"]?["camera.exposure_compensation_ev"].double ?? .nan, fullSizeEV + 0.5, accuracy: 1e-9)
        XCTAssertEqual(applyCommand["limit_preview"], .bool(false))
        model.look.exposureEV = 0

        model.look.metering = .highlights
        await model.lookChanged()
        XCTAssertNil(model.errorMessage)
        XCTAssertEqual(model.image?.lockedEV.count, 2, "each metering is measured once")
        XCTAssertNotEqual(model.originalEV, fullSizeEV)

        model.look.film = "kodak_kodachrome_64"
        await model.lookChanged(isDragging: true)
        XCTAssertNil(model.look.paper, "slides drop the paper")
        XCTAssertEqual(model.preview?.width, Int(BridgeModel.dragLongEdge))

        // The loupe stays inside the frame, renders at 100% and keeps the grain size of the full frame.
        await model.showLoupe(at: CGPoint(x: 0.99, y: 0.99))
        XCTAssertNil(model.errorMessage)
        let loupe = try XCTUnwrap(model.loupe)
        XCTAssertEqual(loupe.rect, CGRect(x: 3000 - Loupe.side, y: 2000 - Loupe.side, width: Loupe.side, height: Loupe.side))
        XCTAssertEqual(loupe.film?.width, Loupe.side)
        XCTAssertEqual(loupe.original?.width, Loupe.side)
        let loupeCommand = model.renderCommand(look: model.look, image: image, outputSpace: "sRGB", loupe: loupe)
        XCTAssertEqual(loupeCommand["params"]?["camera.film_format_mm"].double ?? .nan, 36 * Double(Loupe.side) / 3000, accuracy: 1e-9)
        model.hideLoupe()
        XCTAssertFalse(FileManager.default.fileExists(atPath: loupe.input.path), "the crop is deleted with the loupe")

        // The look outlives the app, without the per-image exposure.
        model.look.exposureEV = 0.7
        await model.lookChanged()
        let restarted = BridgeModel(defaults: defaults)
        await restarted.start()
        defer { restarted.stop() }
        XCTAssertEqual(restarted.look.film, "kodak_kodachrome_64")
        XCTAssertEqual(restarted.look.exposureEV, 0)
    }

    /// Open and Apply through a running Capture One. Opt in with FILMBRIDGE_LIVE_C1=1 and
    /// FILMBRIDGE_APPLESCRIPT; only on the throwaway documents, because it adds an image.
    func testLiveOpenAndApply() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["FILMBRIDGE_LIVE_C1"] == "1", "live Capture One test not enabled")
        let selection = try await CaptureOne.selection()
        try XCTSkipUnless(["c1-spike", "c1-spike-catalog"].contains(selection.documentName), "open a throwaway document")
        let model = BridgeModel(defaults: defaults)
        await model.start()
        defer { model.stop() }

        var started = ContinuousClock.now
        await model.openSelected()
        XCTAssertNil(model.errorMessage)
        let image = try XCTUnwrap(model.image)
        print("LIVE open \(image.name) \(image.width)x\(image.height) in \(ContinuousClock.now - started), EV \(model.originalEV), backend \(model.backend ?? "?")")

        started = ContinuousClock.now
        await model.apply()
        XCTAssertTrue(model.isPlacing, "the import runs after apply returns")
        print("LIVE apply returned in \(ContinuousClock.now - started)")
        while model.isPlacing { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertNil(model.errorMessage)
        print("LIVE placed in \(ContinuousClock.now - started): \(model.status ?? "")")
        XCTAssertTrue(model.status?.hasPrefix("Added ") == true)
        let afterApply = try await CaptureOne.selection()
        XCTAssertEqual(afterApply.imagePath, image.selection.imagePath, "Apply leaves the source selected")
    }

    private func autoExposureEV(export: URL, model: BridgeModel, metering: Metering) async throws -> Double {
        let catalog = try XCTUnwrap(model.catalog)
        let engine = EngineClient(paths: try EnginePaths.locate(), logURL: directory.appendingPathComponent("check.log"))
        defer { engine.stop() }
        var look = try Look(film: BridgeModel.defaultFilm).validated(in: catalog)
        look.metering = metering
        let (_, reply) = try await engine.request([
            "command": .string("render"), "input": .string(export.path), "film": .string(look.film),
            "paper": .string(look.helperPaper(in: catalog)),
            "params": Look.params(defaults: catalog.defaults, overrides: look.meteringOverrides()),
            "limit_preview": .bool(false), "preview_path": .string(directory.appendingPathComponent("check.rgba").path),
        ])
        return reply["film_histogram.ev"].double
    }

    private func writeGradientTIFF(to url: URL, width: Int, height: Int) throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let colors = [CGColor(red: 0.05, green: 0.1, blue: 0.3, alpha: 1), CGColor(red: 1, green: 0.9, blue: 0.7, alpha: 1)]
        let gradient = try XCTUnwrap(CGGradient(colorsSpace: nil, colors: colors as CFArray, locations: nil))
        context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: width, y: height), options: [])
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, "public.tiff" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
    }
}
