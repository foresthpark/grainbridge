import Foundation
import XCTest

final class FixtureTests: XCTestCase {
    func testCatalogFixtureIsProtocolOne() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "Fixtures/helper-8cff4c2/catalog_full", withExtension: "json"))
        let catalog = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        XCTAssertEqual(catalog["protocol"] as? Int, 1)
    }
}
