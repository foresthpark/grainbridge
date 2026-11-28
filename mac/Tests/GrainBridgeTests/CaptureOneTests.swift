import Foundation
import XCTest
@testable import GrainBridge

final class CaptureOneTests: XCTestCase {
    /// get_context output recorded by the Phase 0f probe on the throwaway catalog.
    private let catalogReport = """
    app_version: Capture One Pro 16.9
    document_name: c1-spike-catalog
    document_kind: catalog
    document_path: /Users/forestpark/Documents/
    selected_count: 1
    variant: DSCF8527 3_sf_kodak_kodachrome_64
      image_path: /Volumes/Volume2/Photo Library/Oct 23 2026/DSCF8527 3_sf_kodak_kodachrome_64.tif
      image_dimensions: 5151x7727
      crop_size: 5152x7728
      film_curve: Auto
    """

    func testParsesCatalogSelection() throws {
        let selection = try CaptureOne.parseSelection(catalogReport)
        XCTAssertEqual(selection.documentName, "c1-spike-catalog")
        XCTAssertFalse(selection.isSession)
        XCTAssertEqual(selection.imagePath.path, "/Volumes/Volume2/Photo Library/Oct 23 2026/DSCF8527 3_sf_kodak_kodachrome_64.tif")
        XCTAssertEqual(selection.variantName, "DSCF8527 3_sf_kodak_kodachrome_64")
        XCTAssertEqual(selection.cropFraction, 1, "one pixel over the image size is capped at 1")
    }

    func testParsesCroppedSessionSelection() throws {
        let report = """
        document_kind: session
        captures_folder: /Users/me/c1-spike/Capture/
        selected_count: 1
        variant: IMG_1
          image_path: /Users/me/c1-spike/Capture/IMG_1.CR3
          image_dimensions: 6720x4480
          crop_size: 3360x2240
        """
        let selection = try CaptureOne.parseSelection(report)
        XCTAssertTrue(selection.isSession)
        XCTAssertEqual(selection.capturesFolder?.path, "/Users/me/c1-spike/Capture")
        XCTAssertEqual(selection.cropFraction, 0.5)
    }

    func testParsesSeveralSelectedVariantsForBatch() throws {
        let report = """
        app_version: Capture One Pro 16.9
        document_name: c1-spike.cosessiondb
        selected_count: 2
        variant: Canon-eos-r-raw-00004
          variant_id: 1
          image_path: /raws/Canon.cr3
          image_dimensions: 6719x4480
        variant: DSCF8527
          variant_id: 2
          image_dimensions: 5151x7727
        """
        let variants = try CaptureOne.parseSelectedVariants(report)
        XCTAssertEqual(variants, [SelectedVariant(id: "1", name: "Canon-eos-r-raw-00004", pixels: 6719 * 4480),
                                  SelectedVariant(id: "2", name: "DSCF8527", pixels: 5151 * 7727)])
        XCTAssertThrowsError(try CaptureOne.parseSelectedVariants("selected_count: 0\n"))
        // Two results plus the larger image's export and result in flight, 6 bytes a pixel.
        let canon: Int64 = 6719 * 4480, fuji: Int64 = 5151 * 7727
        let expected = (canon + fuji + 2 * fuji) * 6
        XCTAssertEqual(BridgeModel.batchBytesNeeded(variants), expected)
    }

    func testNoDocumentIsReportedPlainly() {
        XCTAssertThrowsError(try CaptureOne.parseSelection("app_version: Capture One Pro 16.9\nno_document: true\n")) { error in
            XCTAssertEqual((error as? EngineError)?.message, "Open a session or catalog in Capture One")
        }
    }

    func testNeedsExactlyOneSelected() {
        XCTAssertThrowsError(try CaptureOne.parseSelection("selected_count: 0\n"))
        XCTAssertThrowsError(try CaptureOne.parseSelection("selected_count: 2\n"))
    }

    func testFreeNameNeverOverwrites() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("names-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        XCTAssertEqual(CaptureOne.freeName(in: folder, base: "a_sf_x").lastPathComponent, "a_sf_x.tif")
        FileManager.default.createFile(atPath: folder.appendingPathComponent("a_sf_x.tif").path, contents: Data())
        FileManager.default.createFile(atPath: folder.appendingPathComponent("a_sf_x_2.tif").path, contents: Data())
        XCTAssertEqual(CaptureOne.freeName(in: folder, base: "a_sf_x").lastPathComponent, "a_sf_x_3.tif")
    }

    /// Against a running Capture One. Opt in with GRAINBRIDGE_LIVE_C1=1 and GRAINBRIDGE_APPLESCRIPT,
    /// and only on the throwaway documents, because it exports and imports a file.
    func testLiveExportAndPlace() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["GRAINBRIDGE_LIVE_C1"] == "1", "live Capture One test not enabled")
        let selection = try await CaptureOne.selection()
        try XCTSkipUnless(["c1-spike", "c1-spike-catalog"].contains((selection.documentName as NSString).deletingPathExtension),
                          "open a throwaway document, not \(selection.documentName)")
        let folder = CaptureOne.newExportFolder()
        defer { try? FileManager.default.removeItem(at: folder) }

        let started = ContinuousClock.now
        let exported = try await CaptureOne.exportFull(to: folder)
        print("LIVE export \(exported.lastPathComponent) in \(ContinuousClock.now - started)")
        let size = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: exported.path)[.size] as? Int)
        XCTAssertGreaterThan(size, 1_000_000)
        let after = try await CaptureOne.selection()
        XCTAssertEqual(after.imagePath, selection.imagePath, "the selection is restored after the clone is deleted")

        let placed = try await CaptureOne.placeResult(exported, for: selection, film: "live_test")
        print("LIVE placed at \(placed.path)")
        XCTAssertTrue(FileManager.default.fileExists(atPath: placed.path))
        XCTAssertNotEqual(placed, selection.imagePath)
        let afterPlace = try await CaptureOne.selection()
        XCTAssertEqual(afterPlace.imagePath, selection.imagePath, "placing selects the source again")
    }
}
