import Foundation
import XCTest
@testable import GrainBridge

final class FavouritesTests: XCTestCase {
    private static let suiteName = "grain-bridge-favourites-tests"
    private var defaults: UserDefaults!
    private var catalog: Catalog!

    override func setUpWithError() throws {
        defaults = try XCTUnwrap(UserDefaults(suiteName: Self.suiteName))
        defaults.removePersistentDomain(forName: Self.suiteName)
        let url = try XCTUnwrap(Bundle.module.url(forResource: "Fixtures/helper-8cff4c2/catalog_full", withExtension: "json"))
        catalog = Catalog(try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: url)))
    }

    override func tearDown() { defaults.removePersistentDomain(forName: Self.suiteName) }

    func testTogglePersistsAcrossInstances() {
        var favourites = Favourites(defaults: defaults)
        favourites.toggle("kodak_portra_400")
        XCTAssertTrue(Favourites(defaults: defaults).contains("kodak_portra_400"))
    }

    func testToggleTwiceRemoves() {
        var favourites = Favourites(defaults: defaults)
        favourites.toggle("kodak_portra_400")
        favourites.toggle("kodak_portra_400")
        XCTAssertFalse(favourites.contains("kodak_portra_400"))
        XCTAssertEqual(Favourites(defaults: defaults).ids, [])
    }

    /// A stock the engine no longer ships is skipped, not shown blank.
    func testUnknownStockSkipped() {
        var favourites = Favourites(defaults: defaults)
        favourites.toggle("kodak_ektar_100")
        favourites.toggle("gone_film")
        favourites.toggle("kodak_portra_400")
        XCTAssertEqual(favourites.stocks(in: catalog).map(\.id), ["kodak_ektar_100", "kodak_portra_400"], "in the order starred")
    }
}
