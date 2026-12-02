import CoreGraphics
import Foundation
import ImageIO
import XCTest
@testable import GrainBridge

@MainActor
final class BridgeModelTests: XCTestCase {
    private let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../..").standardized
    private var directory: URL!
    /// An emptied store per test, so a look saved by one run never leaks into the next or into the app.
    private var defaults: UserDefaults!
    private static let suiteName = "grain-bridge-tests"

    override func setUpWithError() throws {
        let helper = repo.appendingPathComponent("vendor/negs/target/release/spektrafilm-native")
        try XCTSkipUnless(FileManager.default.isExecutableFile(atPath: helper.path), "helper not built")
        setenv("GRAINBRIDGE_HELPER", helper.path, 1)
        setenv("GRAINBRIDGE_DATA", repo.appendingPathComponent("vendor/negs/data").path, 1)
        defaults = UserDefaults(suiteName: Self.suiteName)
        defaults.removePersistentDomain(forName: Self.suiteName)
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("model-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let directory { try? FileManager.default.removeItem(at: directory) }
        defaults?.removePersistentDomain(forName: Self.suiteName)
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

    func testStocksAreGroupedNegativeSlideCinemaBlackAndWhite() async throws {
        let model = BridgeModel(defaults: defaults)
        await model.start()
        defer { model.stop() }
        let catalog = try XCTUnwrap(model.catalog)
        let groups = StockList.groups(catalog, query: "")
        XCTAssertEqual(groups.map(\.name), ["Negative", "Slide", "Cinema", "Black and white"])
        XCTAssertEqual(groups.flatMap(\.films).count, catalog.films.count, "every film is in one group")
        XCTAssertTrue(groups[1].films.contains { $0.id == "kodak_kodachrome_64" })
        XCTAssertTrue(groups[2].films.contains { $0.id == "kodak_vision3_500t" })
        XCTAssertEqual(Set(groups[3].films.map(\.id)), Set(catalog.films.filter(\.isBW).map(\.id)))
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

        try await model.open(input: export, source: .captureOneEdit, workFolder: workFolder(), selection: selection)
        let image = try XCTUnwrap(model.image)
        XCTAssertEqual(image.width, 3000)
        XCTAssertEqual(model.original?.width, 3000)
        XCTAssertEqual(try XCTUnwrap(model.preview).width, Int(BridgeModel.settledLongEdge), "settled preview is scaled to 2400 px")
        XCTAssertEqual(model.look.paper, "kodak_portra_endura")
        let report = model.diagnostics(captureOne: "Capture One Pro 16.9")
        XCTAssertTrue(report.contains("Preview settled"))
        XCTAssertFalse(report.contains(directory.path), "diagnostics never include paths")
        let films = try XCTUnwrap(model.catalog).films
        XCTAssertEqual(model.thumbnails.count, films.count, "every film has a thumbnail")
        XCTAssertEqual(model.thumbnails["kodak_ektar_100"]?.width, BridgeModel.thumbnailLongSide)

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

        // Every metering method: the draft EV equals the full-size one.
        for metering in [Metering.highlights, .balanced] {
            model.look.metering = metering
            await model.lookChanged()
            let fullEV = try await autoExposureEV(export: export, model: model, metering: metering)
            XCTAssertEqual(model.originalEV, fullEV, accuracy: 1e-6, "\(metering)")
        }
        model.look.metering = .highlights
        await model.lookChanged()

        model.look.film = "kodak_kodachrome_64"
        await model.lookChanged(isDragging: true)
        XCTAssertNil(model.look.paper, "slides drop the paper")
        XCTAssertEqual(model.preview?.width, Int(BridgeModel.dragLongEdge))

        // Zoom renders a larger settled preview, up to the image itself.
        await model.setZoom(2)
        XCTAssertEqual(model.preview?.width, 3000, "2× of 2400 px is capped at the 3000 px image")
        await model.setZoom(1)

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
        XCTAssertFalse(FileManager.default.fileExists(atPath: try XCTUnwrap(loupe.crop).path), "the crop is deleted with the loupe")

        // Snapshots: pinned looks render for the grid, restore on click and come back with the image.
        model.look.film = "kodak_portra_400"
        await model.lookChanged()
        await model.addSnapshot()
        await model.addSnapshot()
        XCTAssertEqual(model.snapshots.count, 1, "the same look is pinned once")
        model.look.film = "kodak_ektar_100"
        await model.lookChanged()
        await model.addSnapshot()
        XCTAssertEqual(model.snapshots.map(\.look.film), ["kodak_portra_400", "kodak_ektar_100"])
        XCTAssertEqual(model.snapshots.compactMap(\.frame).map(\.width), [Int(BridgeModel.snapshotLongEdge), Int(BridgeModel.snapshotLongEdge)])
        await model.showLoupe(at: CGPoint(x: 0.3, y: 0.3))
        XCTAssertEqual(model.snapshots.compactMap(\.loupeFrame).map(\.width), [Loupe.side, Loupe.side], "the grid compares one 100% region")
        model.hideLoupe()
        model.restoreSnapshot(model.snapshots[0])
        XCTAssertEqual(model.look.film, "kodak_portra_400")
        await model.loadSnapshots()
        XCTAssertEqual(model.snapshots.count, 2, "kept for this image")
        model.snapshots.forEach(model.removeSnapshot)
        model.look.film = "kodak_kodachrome_64"

        // The look outlives the app, without the per-image exposure.
        model.look.exposureEV = 0.7
        await model.lookChanged()
        let restarted = BridgeModel(defaults: defaults)
        await restarted.start()
        defer { restarted.stop() }
        XCTAssertEqual(restarted.look.film, "kodak_kodachrome_64")
        XCTAssertEqual(restarted.look.exposureEV, 0)
    }

    /// The app's bundled Open entries reach Capture One's Scripts menu, and an out-of-date entry is replaced.
    func testInstallOpenEntriesCopiesAndUpdates() throws {
        let bundled = directory.appendingPathComponent("bundled"), menu = directory.appendingPathComponent("menu")
        try FileManager.default.createDirectory(at: bundled, withIntermediateDirectories: true)
        try Data("new".utf8).write(to: bundled.appendingPathComponent("Open raw in Grain Bridge.scpt"))
        let store = PresetStore(folder: directory.appendingPathComponent("presets"), scripts: menu)
        store.installOpenEntries(from: bundled)
        let installed = menu.appendingPathComponent("Open raw in Grain Bridge.scpt")
        XCTAssertEqual(try Data(contentsOf: installed), Data("new".utf8))
        try Data("old".utf8).write(to: installed)
        store.installOpenEntries(from: bundled)
        XCTAssertEqual(try Data(contentsOf: installed), Data("new".utf8))
        PresetStore(folder: directory, scripts: nil).installOpenEntries(from: bundled)  // tests: no menu, no-op
    }

    func testPresetsSaveRenameDuplicateImportAndDelete() async throws {
        let store = PresetStore(folder: directory.appendingPathComponent("presets"))
        let model = BridgeModel(defaults: defaults, presets: store)
        await model.start()
        defer { model.stop() }
        XCTAssertEqual(model.presets, [])

        model.look = try Look(film: "kodak_ektar_100", formatLongEdgeMM: 56, exposureEV: 0.3).validated(in: XCTUnwrap(model.catalog))
        model.saveCurrentLookAsPreset(named: "Ektar medium format")
        let saved = try XCTUnwrap(model.presets.first)
        XCTAssertEqual(saved.look, model.look)

        model.renamePreset(saved, to: "Ektar 645")
        model.duplicatePreset(try XCTUnwrap(model.presets.first))
        XCTAssertEqual(model.presets.map(\.name), ["Ektar 645", "Ektar 645 copy"])

        let exported = directory.appendingPathComponent("shared.json")
        model.exportPreset(model.presets[0], to: exported)
        model.importPreset(from: exported)
        XCTAssertEqual(model.presets.count, 3, "an import is added, never replacing")
        XCTAssertEqual(Set(model.presets.map(\.id)).count, 3)

        model.look = Look(film: BridgeModel.defaultFilm)
        model.applyPreset(model.presets[0])
        XCTAssertEqual(model.look.film, "kodak_ektar_100")
        XCTAssertEqual(model.look.formatLongEdgeMM, 56)

        // A preset naming a stock this engine lacks is shown, disabled, with the reason.
        var missing = Preset(name: "Gone", look: Look(film: "kodak_ektar_100"))
        missing.look.film = "no_such_film"
        try store.save(missing)
        model.reloadPresets()
        let gone = try XCTUnwrap(model.presets.first { $0.name == "Gone" })
        XCTAssertTrue(model.presetProblem(gone)?.contains("no_such_film") == true)
        model.applyPreset(gone)
        XCTAssertEqual(model.look.film, "kodak_ektar_100", "a broken preset changes nothing")

        model.presets.forEach(model.deletePreset)
        XCTAssertEqual(model.presets, [])
    }

    /// A result opened again restores the look it was made with and names its source.
    /// A preset is a complete look: one saved before film character puts the character back to defaults.
    func testPresetReplacesCharacter() async throws {
        let model = BridgeModel(defaults: defaults, presets: PresetStore(folder: directory.appendingPathComponent("presets")))
        await model.start()
        defer { model.stop() }
        model.look.character = FilmCharacter(halation: 2)
        let json = #"{"schema":1,"film":"kodak_portra_400","paper":"kodak_portra_endura","formatLongEdgeMM":36,"exposureEV":0,"grainActive":true,"metering":"subject"}"#
        let old = try JSONDecoder().decode(Look.self, from: Data(json.utf8))
        model.applyPreset(Preset(name: "Old", look: old))
        XCTAssertNil(model.look.character)
    }

    func testRecordsRestoreTheLookOfAResult() async throws {
        let records = RenderRecords(file: directory.appendingPathComponent("renders.json"))
        let model = BridgeModel(defaults: defaults, records: records)
        await model.start()
        defer { model.stop() }
        var look = Look(film: "kodak_ektar_100")
        look.formatLongEdgeMM = 70
        look.metering = .highlights
        let output = directory.appendingPathComponent("photo_sf_kodak_ektar_100.tif")
        try records.add(RenderRecord(output: output.path, source: "/photos/photo.RAF", sourceVariant: "photo", look: look,
                                     lockedEV: 1.5, cropFraction: 1, engine: "negs 0000000", created: Date()))
        XCTAssertEqual(records.all().count, 1)

        let record = try XCTUnwrap(records.record(forOutput: URL(fileURLWithPath: output.path + "/../" + output.lastPathComponent)))
        XCTAssertNil(records.record(forOutput: directory.appendingPathComponent("other.tif")))
        model.restore(record)
        XCTAssertEqual(model.look.film, "kodak_ektar_100")
        XCTAssertEqual(model.look.formatLongEdgeMM, 70)
        XCTAssertEqual(model.look.metering, .highlights)
        XCTAssertEqual(model.look.paper, "kodak_portra_endura", "validated: the film's target print")
        XCTAssertTrue(model.status?.contains("photo.RAF") == true)
        XCTAssertTrue(model.status?.contains("may differ") == true, "a different engine is called out")
    }

    /// Step 17 input matrix: odd exports either open or fail with a message, never crash or hang.
    func testInputMatrixOpensOrExplains() async throws {
        let model = BridgeModel(defaults: defaults)
        await model.start()
        defer { model.stop() }
        let cases: [(name: String, width: Int, height: Int, bits: Int, alpha: Bool, profile: CGColorSpace?)] = [
            ("8-bit sRGB", 1200, 800, 8, false, CGColorSpace(name: CGColorSpace.sRGB)),
            ("16-bit with alpha", 1200, 800, 16, true, CGColorSpace(name: CGColorSpace.displayP3)),
            ("no profile", 1200, 800, 16, false, nil),
            ("tiny", 32, 24, 8, false, CGColorSpace(name: CGColorSpace.sRGB)),
            ("portrait", 800, 1200, 16, false, CGColorSpace(name: CGColorSpace.sRGB)),
        ]
        for item in cases {
            let url = directory.appendingPathComponent("\(item.name).tif")
            try writeTIFF(to: url, width: item.width, height: item.height, bits: item.bits, alpha: item.alpha, profile: item.profile)
            do {
                try await model.open(input: url, source: .captureOneEdit, workFolder: workFolder(), selection: Selection(documentName: "test", isSession: true, capturesFolder: nil,
                                                                     imagePath: url, variantName: item.name, cropFraction: 1))
                XCTAssertEqual(model.image?.width, item.width, item.name)
                XCTAssertNotNil(model.preview, item.name)
                print("INPUT \(item.name): opens")
            } catch {
                XCTAssertFalse(error.localizedDescription.isEmpty, item.name)
                print("INPUT \(item.name): \(error.localizedDescription)")
            }
        }
    }

    private func writeTIFF(to url: URL, width: Int, height: Int, bits: Int, alpha: Bool, profile: CGColorSpace?) throws {
        let space = profile ?? CGColorSpaceCreateDeviceRGB()
        let info = (alpha ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast).rawValue | (bits == 16 ? CGBitmapInfo.byteOrder16Little.rawValue : 0)
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: bits, bytesPerRow: 0,
                                              space: space, bitmapInfo: info))
        let colors = [CGColor(red: 0.05, green: 0.1, blue: 0.3, alpha: 1), CGColor(red: 1, green: 0.9, blue: 0.7, alpha: 1)]
        context.drawLinearGradient(try XCTUnwrap(CGGradient(colorsSpace: nil, colors: colors as CFArray, locations: nil)),
                                   start: .zero, end: CGPoint(x: width, y: height), options: [])
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, "public.tiff" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
    }

    /// The engine dying between renders shows an error at most once, then the next change renders again.
    /// B&W development against the real helper: a chosen time changes the render, the default equals HP5's own
    /// 6.5 min, only the selected film's thumbnail is redrawn, and a render record keeps the times.
    func testDevelopmentTimeRendersAndRedrawsOneThumbnail() async throws {
        let model = BridgeModel(defaults: defaults, records: RenderRecords(file: directory.appendingPathComponent("records.json")),
                                presets: PresetStore(folder: directory.appendingPathComponent("presets")))
        await model.start()
        defer { model.stop() }
        let export = directory.appendingPathComponent("photo.tif")
        try writeGradientTIFF(to: export, width: 1200, height: 800)
        model.look = try Look(film: "ilford_hp5_plus").validated(in: XCTUnwrap(model.catalog))
        try await model.open(input: export, source: .captureOneEdit, workFolder: workFolder(), selection: Selection(documentName: "test", isSession: true, capturesFolder: nil,
                                                                  imagePath: export, variantName: "photo", cropFraction: 1))
        let atDefault = try pixels(XCTUnwrap(model.preview))
        let thumbnails = model.thumbnails
        XCTAssertEqual(thumbnails.count, try XCTUnwrap(model.catalog).films.count)

        model.look.filmDevelopmentMinutes = 14
        await model.lookChanged()
        XCTAssertNil(model.errorMessage)
        XCTAssertNotEqual(try pixels(XCTUnwrap(model.preview)), atDefault, "14 min renders differently")
        let redrawn = thumbnails.keys.filter { model.thumbnails[$0] !== thumbnails[$0] }
        XCTAssertEqual(redrawn, ["ilford_hp5_plus"], "only the selected film's thumbnail is redrawn")

        model.look.filmDevelopmentMinutes = 6.5
        await model.lookChanged()
        XCTAssertEqual(try pixels(XCTUnwrap(model.preview)), atDefault, "HP5's default is 6.5 min")

        model.look.filmDevelopmentMinutes = 9.5
        let record = RenderRecord(output: directory.appendingPathComponent("photo_sf.tif").path, source: export.path, sourceVariant: "photo",
                                  look: model.look, lockedEV: 0, cropFraction: 1, engine: "negs 0000000", created: Date())
        try model.records.add(record)
        XCTAssertEqual(model.records.record(forOutput: URL(fileURLWithPath: record.output))?.look.filmDevelopmentMinutes, 9.5)
    }

    private func pixels(_ image: CGImage) throws -> Data {
        try XCTUnwrap(image.dataProvider?.data as Data?)
    }

    func testRecoversWhenTheEngineDies() async throws {
        // A private copy of the helper, so killing it never touches a running Grain Bridge.
        let helper = directory.appendingPathComponent("spektrafilm-native")
        try FileManager.default.copyItem(atPath: ProcessInfo.processInfo.environment["GRAINBRIDGE_HELPER"]!, toPath: helper.path)
        let shared = ProcessInfo.processInfo.environment["GRAINBRIDGE_HELPER"]!
        setenv("GRAINBRIDGE_HELPER", helper.path, 1)
        defer { setenv("GRAINBRIDGE_HELPER", shared, 1) }
        let model = BridgeModel(defaults: defaults)
        await model.start()
        defer { model.stop() }
        let export = directory.appendingPathComponent("photo.tif")
        try writeGradientTIFF(to: export, width: 1200, height: 800)
        try await model.open(input: export, source: .captureOneEdit, workFolder: workFolder(), selection: Selection(documentName: "test", isSession: true, capturesFolder: nil,
                                                                  imagePath: export, variantName: "photo", cropFraction: 1))
        let before = try XCTUnwrap(model.preview)

        let killer = Process()
        killer.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
        killer.arguments = ["-9", "-f", helper.path]
        try killer.run()
        killer.waitUntilExit()
        try await Task.sleep(for: .milliseconds(200))

        model.look.grainActive.toggle()
        await model.lookChanged()
        if model.errorMessage != nil { await model.lookChanged() } // the dead pipe may cost one render
        XCTAssertNil(model.errorMessage)
        XCTAssertFalse(try XCTUnwrap(model.preview) === before, "a new frame was rendered by the restarted engine")
    }

    /// Edit-to-frame times on a 30 MP image (target under 150 ms, plan 0g). Opt in with GRAINBRIDGE_MEASURE=1.
    func testMeasurePreviewTimes() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["GRAINBRIDGE_MEASURE"] == "1", "measurement not enabled")
        let model = BridgeModel(defaults: defaults)
        await model.start()
        defer { model.stop() }
        let export = directory.appendingPathComponent("photo.tif")
        try writeGradientTIFF(to: export, width: 6720, height: 4480)
        try await model.open(input: export, source: .captureOneEdit, workFolder: workFolder(), selection: Selection(documentName: "test", isSession: true, capturesFolder: nil,
                                                                  imagePath: export, variantName: "photo", cropFraction: 1))
        func time(_ label: String, _ change: () async -> Void) async {
            var samples: [Duration] = []
            for _ in 0..<5 {
                let started = ContinuousClock.now
                await change()
                samples.append(ContinuousClock.now - started)
            }
            print("MEASURE \(label): median \(samples.sorted()[2]), all \(samples)")
        }
        let films = ["kodak_portra_400", "kodak_ektar_100", "fujifilm_pro_400h"]
        var next = 0
        await time("film change, settled 2400 px") { next += 1; model.look.film = films[next % 3]; await model.lookChanged() }
        await time("exposure drag, 1000 px") { model.look.exposureEV += 0.1; await model.lookChanged(isDragging: true) }
        await time("grain toggle, settled") { model.look.grainActive.toggle(); await model.lookChanged() }
        await model.showLoupe(at: CGPoint(x: 0.5, y: 0.5))
        await time("loupe move") { await model.showLoupe(at: CGPoint(x: Double.random(in: 0...1), y: Double.random(in: 0...1))) }
        XCTAssertNil(model.errorMessage)
    }

    /// Open, loupe and Apply's render and save on a large TIFF, without Capture One.
    /// Opt in with GRAINBRIDGE_LARGE_TIFF=<path to a full-size 16-bit ProPhoto TIFF>.
    func testLargeImageOpenLoupeAndApply() async throws {
        guard let large = ProcessInfo.processInfo.environment["GRAINBRIDGE_LARGE_TIFF"] else { throw XCTSkip("large image test not enabled") }
        let path = URL(fileURLWithPath: large)
        let model = BridgeModel(defaults: defaults)
        await model.start()
        defer { model.stop() }
        var started = ContinuousClock.now
        try await model.open(input: path, source: .captureOneEdit, workFolder: workFolder(), selection: Selection(documentName: "test", isSession: true, capturesFolder: nil,
                                                                imagePath: path, variantName: "large", cropFraction: 1))
        let image = try XCTUnwrap(model.image)
        print("LARGE open \(image.width)x\(image.height) in \(ContinuousClock.now - started)")
        started = ContinuousClock.now
        await model.showLoupe(at: CGPoint(x: 0.5, y: 0.5))
        print("LARGE first loupe (decodes the export) in \(ContinuousClock.now - started)")
        started = ContinuousClock.now
        await model.showLoupe(at: CGPoint(x: 0.2, y: 0.8))
        print("LARGE next loupe in \(ContinuousClock.now - started)")
        XCTAssertNil(model.errorMessage)

        started = ContinuousClock.now
        let output = directory.appendingPathComponent("large-result.tif")
        let render = try model.applyRenderCommand(look: model.look, image: image)
        _ = try await XCTUnwrap(model.engine).renderThenSave(render: render, save: [
            "output": .string(output.path),
            "save_options": .object(["bit_depth": .number(16), "color_space": .string("ProPhoto RGB"),
                                     "copy_metadata": .bool(true), "jpeg_quality": .number(95)]),
        ])
        print("LARGE apply render and save in \(ContinuousClock.now - started)")
        let saved = try XCTUnwrap(CGImageSourceCreateWithURL(output as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
        XCTAssertEqual(saved.width, image.width)
        XCTAssertEqual(saved.bitsPerComponent, 16)
    }

    /// Batch through a running Capture One. Opt in with GRAINBRIDGE_LIVE_C1=1 and GRAINBRIDGE_BATCH_IDS="1 2"
    /// (variant ids in the throwaway document's current collection). Adds one result per id.
    func testLiveBatch() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["GRAINBRIDGE_LIVE_C1"] == "1", "live Capture One test not enabled")
        let ids = try XCTUnwrap(ProcessInfo.processInfo.environment["GRAINBRIDGE_BATCH_IDS"]?.split(separator: " ").map(String.init))
        try await CaptureOne.select(ids)
        let selection = try await CaptureOne.selectedVariants()
        XCTAssertEqual(selection.map(\.id), ids)
        let document = try await CaptureOne.runScript("get_context")
        try XCTSkipUnless(document.contains("document_name: c1-spike"), "open a throwaway document")
        let model = BridgeModel(defaults: defaults, records: RenderRecords(file: directory.appendingPathComponent("renders.json")),
                                presets: PresetStore(folder: directory.appendingPathComponent("presets")))
        await model.start()
        defer { model.stop() }
        let started = ContinuousClock.now
        await model.runBatch(look: Look(film: "kodak_ektar_100"), policy: .shared)
        print("LIVE batch \(ids.count) images in \(ContinuousClock.now - started): \(model.batch.map(\.state))")
        XCTAssertTrue(model.batch.allSatisfy { if case .done = $0.state { true } else { false } })
        XCTAssertEqual(model.records.all().count, ids.count, "every result is recorded for re-edit")
        let after = try await CaptureOne.selectedVariants()
        XCTAssertEqual(after.map(\.id), ids, "the starting selection is restored")
    }

    /// Open and Apply through a running Capture One. Opt in with GRAINBRIDGE_LIVE_C1=1 and
    /// GRAINBRIDGE_APPLESCRIPT; only on the throwaway documents, because it adds an image.
    func testLiveOpenAndApply() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["GRAINBRIDGE_LIVE_C1"] == "1", "live Capture One test not enabled")
        let selection = try await CaptureOne.selection()
        try XCTSkipUnless(["c1-spike", "c1-spike-catalog"].contains((selection.documentName as NSString).deletingPathExtension),
                          "open a throwaway document") // sessions report "c1-spike.cosessiondb"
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

    /// A new work folder inside the test directory, as BridgeModel.openSelected makes one per open.
    private func workFolder() throws -> URL {
        let folder = directory.appendingPathComponent("work-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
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
