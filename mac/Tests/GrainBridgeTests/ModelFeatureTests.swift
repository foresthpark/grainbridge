import Foundation
import XCTest
@testable import GrainBridge

/// Compare and workflow features (IMPLEMENTATION Step 28) on an open handed photo, against the real helper.
@MainActor
final class ModelFeatureTests: XCTestCase, HandedPhotoTests {
    private static let suiteName = "grain-bridge-feature-tests"
    var directory: URL!
    var defaults: UserDefaults!

    override func setUpWithError() throws {
        (directory, defaults) = try handedTestEnvironment(suiteName: Self.suiteName)
    }

    override func tearDownWithError() throws {
        if let directory { try? FileManager.default.removeItem(at: directory) }
        defaults?.removePersistentDomain(forName: Self.suiteName)
    }

    private func change(_ model: BridgeModel, film: String) async {
        model.look.film = film
        await model.lookChanged()
    }

    func testSwapTogglesBetweenTwoLooks() async throws {
        let model = await startedModel()
        defer { model.stop() }
        try await openedHanded(model, look: Look(film: "kodak_portra_400"))
        await change(model, film: "kodak_ektar_100")
        model.swapWithPreviousLook()
        await model.lookChanged()
        XCTAssertEqual(model.look.film, "kodak_portra_400")
        model.swapWithPreviousLook()
        await model.lookChanged()
        XCTAssertEqual(model.look.film, "kodak_ektar_100")
    }

    func testFirstChangeCanBeUndone() async throws {
        let model = await startedModel()
        defer { model.stop() }
        try await openedHanded(model, look: Look(film: "kodak_portra_400"))
        await change(model, film: "kodak_ektar_100")
        model.undoLook()
        await model.lookChanged()
        XCTAssertEqual(model.look.film, "kodak_portra_400")
        model.redoLook()
        XCTAssertEqual(model.look.film, "kodak_ektar_100")
    }

    func testUndoDoesNotCrossImages() async throws {
        let model = await startedModel()
        defer { model.stop() }
        try await openedHanded(model, look: Look(film: "kodak_portra_400"))
        await change(model, film: "kodak_ektar_100")
        try await openedHanded(model, look: model.look)
        XCTAssertFalse(model.history.canUndo)
        XCTAssertEqual(model.history.entries.count, 1)
    }

    func testBatchLeavesHistoryAlone() async throws {
        let model = await startedModel()
        defer { model.stop() }
        try await openedHanded(model, look: Look(film: "kodak_portra_400"))
        model.isBatchRunning = true
        await change(model, film: "kodak_ektar_100")
        model.isBatchRunning = false
        XCTAssertFalse(model.history.canUndo)
    }

    /// Going back to a look just seen shows the stored frame, with no render.
    func testGoingBackToALookUsesTheCache() async throws {
        let model = await startedModel()
        defer { model.stop() }
        try await openedHanded(model, look: Look(film: "kodak_portra_400"))
        let first = try XCTUnwrap(model.preview)
        await change(model, film: "kodak_ektar_100")
        XCTAssertFalse(model.preview === first)
        model.timings["Preview settled"] = nil
        await change(model, film: "kodak_portra_400")
        XCTAssertNil(model.timings["Preview settled"], "no render")
        XCTAssertTrue(model.preview === first)
    }

    func testCompareAllPapersReplacesPins() async throws {
        let model = await startedModel()
        defer { model.stop() }
        try await openedHanded(model, look: Look(film: "kodak_portra_400"))
        model.look.exposureEV = 0.5
        await model.lookChanged()
        await model.addSnapshot()
        let request = model.gridRequest
        await model.compareAllPapers()
        let catalog = try XCTUnwrap(model.catalog)
        let expected = catalog.comparePapers(for: try XCTUnwrap(catalog.stock("kodak_portra_400")))
        XCTAssertEqual(model.snapshots.map(\.look.paper), expected.map(Optional.init))
        XCTAssertTrue(model.snapshots.allSatisfy { $0.look.exposureEV == 0.5 && $0.frame != nil })
        XCTAssertEqual(model.gridRequest, request + 1)
    }

    func testApplyAddsToRecent() async throws {
        let model = await startedModel()
        defer { model.stop() }
        var look = Look(film: "kodak_ektar_100")
        look.grainActive = false
        try await openedHanded(model, look: look)
        await model.apply()
        XCTAssertNil(model.errorMessage)
        XCTAssertEqual(model.recentLooks.looks.first, model.look)
    }

    func testPresetAndRecentThumbnailsRender() async throws {
        let model = BridgeModel(defaults: defaults, records: RenderRecords(file: directory.appendingPathComponent("records.json")),
                                presets: PresetStore(folder: directory.appendingPathComponent("presets")))
        model.isCaptureOneRunning = { false }
        await model.start()
        defer { model.stop() }
        var look = Look(film: "kodak_ektar_100")
        look.grainActive = false
        try await openedHanded(model, look: look)
        await model.apply()
        model.look.film = "kodak_gold_200"
        model.saveCurrentLookAsPreset(named: "Gold")
        await model.renderThumbnails()
        let preset = try XCTUnwrap(model.presets.first?.look)
        let recent = try XCTUnwrap(model.recentLooks.looks.first)
        XCTAssertNotNil(model.lookThumbnails[preset.thumbnailRuled])
        XCTAssertNotNil(model.lookThumbnails[recent.thumbnailRuled])
    }

    /// The export shows what the grid shows: the current look and the pins.
    func testGridExportNeedsAPin() async throws {
        let model = await startedModel()
        defer { model.stop() }
        try await openedHanded(model, look: Look(film: "kodak_portra_400"))
        XCTAssertNil(model.gridExportImage())
        await model.compareAllPapers()
        let image = try XCTUnwrap(model.gridExportImage())
        XCTAssertEqual(image.width, 3 * GridExport.cellWidth + 4 * GridExport.gap, "five cells, the grid's default 3 columns")
        defaults.set(2, forKey: CompareGrid.columnsKey)
        XCTAssertEqual(try XCTUnwrap(model.gridExportImage()).width, 2 * GridExport.cellWidth + 3 * GridExport.gap,
                       "export follows the columns chosen on screen")
    }

    /// Review fix 1: going back to a cached look while another render runs keeps the cached frame on screen.
    func testCachedLookIsNotOverwrittenByAnOlderRender() async throws {
        let model = await startedModel()
        defer { model.stop() }
        try await openedHanded(model, look: Look(film: "kodak_portra_400"), width: 3000, height: 2000)
        let portra = try XCTUnwrap(model.preview)
        model.look.film = "kodak_ektar_100"
        let slow = Task { await model.lookChanged() }
        for _ in 0..<5 { await Task.yield() }
        model.look.film = "kodak_portra_400"
        await model.lookChanged()
        await slow.value
        XCTAssertTrue(model.preview === portra, "the screen shows the look that is selected")
        XCTAssertEqual(model.settledPreviewLook?.film, "kodak_portra_400")
    }

    /// Review fix 3: a preset metered differently is measured before its thumbnail renders.
    func testLookThumbnailMetersItsOwnMetering() async throws {
        let model = BridgeModel(defaults: defaults, records: RenderRecords(file: directory.appendingPathComponent("records.json")),
                                presets: PresetStore(folder: directory.appendingPathComponent("presets")))
        model.isCaptureOneRunning = { false }
        await model.start()
        defer { model.stop() }
        try await openedHanded(model, look: Look(film: "kodak_portra_400"))
        var highlights = model.look
        highlights.metering = .highlights
        model.applyPreset(Preset(name: "unused", look: highlights))
        model.look.metering = .subject
        model.saveCurrentLookAsPreset(named: "Subject")
        try PresetStore(folder: directory.appendingPathComponent("presets")).save(Preset(name: "Highlights", look: highlights))
        model.reloadPresets()
        await model.renderLookThumbnails()
        XCTAssertNotNil(model.image?.lockedEV[.highlights])
        XCTAssertNotNil(model.lookThumbnails[highlights.thumbnailRuled])
    }

    /// Review fix 4: an Apply's recent look gets its thumbnail without another change.
    func testApplyRendersTheRecentThumbnail() async throws {
        let model = await startedModel()
        defer { model.stop() }
        var look = Look(film: "kodak_ektar_100")
        look.grainActive = false
        try await openedHanded(model, look: look)
        await model.apply()
        XCTAssertNotNil(model.lookThumbnails[model.look.thumbnailRuled])
    }

    /// Review fix 7: no export while a pin is still rendering, so no cell goes missing.
    func testNoExportWhileAPinRenders() async throws {
        let model = await startedModel()
        defer { model.stop() }
        try await openedHanded(model, look: Look(film: "kodak_portra_400"))
        model.snapshots = [Snapshot(look: model.look)]
        XCTAssertFalse(model.canExportGrid)
        XCTAssertNil(model.gridExportImage())
    }
}
