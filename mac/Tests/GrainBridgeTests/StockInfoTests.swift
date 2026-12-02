import Foundation
import XCTest
@testable import GrainBridge

/// "About this film": catalog facts only, in plain words.
final class StockInfoTests: XCTestCase {
    private var catalog: Catalog!

    override func setUpWithError() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "Fixtures/helper-8cff4c2/catalog_full", withExtension: "json"))
        catalog = Catalog(try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: url)))
    }

    private func lines(_ id: String) throws -> [String] {
        StockInfo.lines(for: try XCTUnwrap(catalog.stock(id)), in: catalog).map { "\($0.label): \($0.value)" }
    }

    func testColourNegative() throws {
        XCTAssertEqual(try lines("kodak_portra_400"), [
            "Type: Colour negative",
            "Profile from: spektrafilm",
            "Data: Built from the manufacturer's datasheet",
            "Prints on: Kodak Professional Portra Endura",
            "Grain: RMS granularity 4.5 (lower is finer)",
        ])
    }

    func testBlackAndWhiteWithDevelopmentAndFilters() throws {
        let fp4 = try lines("ilford_fp4_plus")
        XCTAssertEqual(fp4.first, "Type: Black and white negative")
        XCTAssertTrue(fp4.contains("Profile from: Fotufilm"))
        XCTAssertTrue(fp4.contains("Development: 6, 8 or 9 min"))
        XCTAssertTrue(fp4.contains("Filter factors: Green 2.2, Yellow-green 1.2, Yellow 1.1, Orange 2.1, Red 3.3 stops"))
    }

    func testSlideHasNoPrint() throws {
        let trix = try lines("kodak_trix")
        XCTAssertEqual(trix.first, "Type: Black and white slide")
        XCTAssertFalse(trix.contains { $0.hasPrefix("Prints on") })
        XCTAssertFalse(trix.contains { $0.hasPrefix("Development") }, "one time is no choice")
        XCTAssertEqual(try lines("kodak_kodachrome_64").first, "Type: Slide")
    }

    func testCinemaAndUnequalGrain() throws {
        let vision = try lines("kodak_vision3_500t")
        XCTAssertEqual(vision.first, "Type: Cinema negative")
        XCTAssertTrue(vision.contains("Grain: RMS granularity R 9, G 13, B 30 (lower is finer)"))
    }

    func testSourcesAndDataLine() throws {
        XCTAssertTrue(try lines("fujifilm_pro_160c").contains("Profile from: Negs"))
        XCTAssertFalse(try lines("cinestill_800t").contains { $0.hasPrefix("Data") }, "not from a datasheet")
    }
}
