import Foundation
import XCTest
@testable import GrainBridge

/// Capture One's Edit With round trip, without Capture One: spotting the handover, finding the raw, the swap.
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

    /// A TIFF made moments ago is Edit With's; an old one, a JPEG, or one of our own results is an Open With.
    func testSpotsTheEditWithHandover() throws {
        let records = RenderRecords(file: directory.appendingPathComponent("records.json"))
        let model = BridgeModel(records: records, presets: PresetStore(folder: directory.appendingPathComponent("presets")))
        let fresh = try file("photo.tif")
        XCTAssertTrue(model.isEditWithHandover(fresh))
        XCTAssertFalse(model.isEditWithHandover(fresh, now: Date().addingTimeInterval(BridgeModel.editWithWindow + 1)))
        XCTAssertFalse(model.isEditWithHandover(try file("photo.jpg")))
        XCTAssertFalse(model.isEditWithHandover(try file("photo.cr3")))
        let ours = try file("photo_sf_kodak_portra_400.tif")
        try records.add(RenderRecord(output: ours.path, source: "/photos/photo.cr3", sourceVariant: "photo",
                                     look: Look(film: BridgeModel.defaultFilm), lockedEV: 0, cropFraction: 1,
                                     engine: "negs 0000000", created: Date()))
        XCTAssertFalse(model.isEditWithHandover(ours), "a result of ours reopens for re-edit")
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

    func testFindsTheRawBesideTheTIFF() throws {
        let tiff = try file("Canon-eos-r-raw-00004.tif")
        XCTAssertNil(BridgeModel.sourceRaw(beside: tiff))
        _ = try file("Canon-eos-r-raw-00004 1.cr3")
        _ = try file("Canon-eos-r-raw-00004.xmp")
        XCTAssertNil(BridgeModel.sourceRaw(beside: tiff), "another image's raw or a sidecar is not the source")
        let raw = try file("Canon-eos-r-raw-00004.cr3")
        XCTAssertEqual(BridgeModel.sourceRaw(beside: tiff)?.lastPathComponent, raw.lastPathComponent)
    }

    /// The result replaces Capture One's file, and no partial file is left behind.
    func testReplaceSwapsTheFileIn() throws {
        let target = try file("photo.tif", "capture one")
        let rendered = try file("result.tif", "film")
        try BridgeModel.replace(target, with: rendered)
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "film")
        XCTAssertTrue(FileManager.default.fileExists(atPath: rendered.path), "the caller deletes its render")
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.appendingPathExtension("partial").path))
    }
}
