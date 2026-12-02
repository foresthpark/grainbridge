import Foundation
import XCTest
@testable import GrainBridge

final class RecentLooksTests: XCTestCase {
    private static let suiteName = "grain-bridge-recent-tests"
    private var defaults: UserDefaults!
    private var catalog: Catalog!

    override func setUpWithError() throws {
        defaults = try XCTUnwrap(UserDefaults(suiteName: Self.suiteName))
        defaults.removePersistentDomain(forName: Self.suiteName)
        let url = try XCTUnwrap(Bundle.module.url(forResource: "Fixtures/helper-8cff4c2/catalog_full", withExtension: "json"))
        catalog = Catalog(try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: url)))
    }

    override func tearDown() { defaults.removePersistentDomain(forName: Self.suiteName) }

    private func look(_ film: String, ev: Double = 0) -> Look {
        var look = Look(film: film)
        look.exposureEV = ev
        return look
    }

    func testAddDedupsAndCaps() {
        var recent = RecentLooks(defaults: defaults)
        recent.add(look("kodak_portra_400"))
        recent.add(look("kodak_ektar_100"))
        recent.add(look("kodak_portra_400"))
        XCTAssertEqual(recent.looks, [look("kodak_portra_400"), look("kodak_ektar_100")], "newest first, no repeats")
        for i in 0..<10 { recent.add(look("kodak_gold_200", ev: Double(i) / 10)) }
        XCTAssertEqual(recent.looks.count, RecentLooks.limit)
        XCTAssertEqual(recent.looks.first, look("kodak_gold_200", ev: 0.9))
    }

    func testPersists() {
        var recent = RecentLooks(defaults: defaults)
        recent.add(look("kodak_portra_400", ev: 0.3))
        XCTAssertEqual(RecentLooks(defaults: defaults).looks, [look("kodak_portra_400", ev: 0.3)])
    }

    /// A look whose stock this engine no longer ships is left out, not shown blank.
    func testInvalidLookSkipped() {
        var recent = RecentLooks(defaults: defaults)
        recent.add(look("kodak_portra_400"))
        recent.add(look("gone_film"))
        XCTAssertEqual(recent.valid(in: catalog).map(\.film), ["kodak_portra_400"])
    }
}
