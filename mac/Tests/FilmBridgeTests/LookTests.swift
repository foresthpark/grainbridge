import Foundation
import XCTest
@testable import FilmBridge

final class LookTests: XCTestCase {
    private var catalog: Catalog!

    override func setUpWithError() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "Fixtures/helper-8cff4c2/catalog_full", withExtension: "json"))
        catalog = Catalog(try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: url)))
    }

    private func fixture(_ name: String) throws -> JSONValue {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "Fixtures/\(name)", withExtension: "json"))
        return try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: url))
    }

    /// Same ids, papers and slides as upstream 28bf883's colour profiles (dumped from reference/).
    func testCatalogMatchesUpstreamColourStocks() throws {
        let upstream = try fixture("upstream-28bf883-colour-stocks").object
        XCTAssertEqual(Set(catalog.stocks.map(\.id)), Set(upstream.keys))
        for stock in catalog.stocks {
            XCTAssertEqual(stock.isPaper, upstream[stock.id]?["paper"].bool, stock.id)
            XCTAssertEqual(stock.isSlide, upstream[stock.id]?["slide"].bool, stock.id)
        }
    }

    func testValidationFillsAndDropsPaper() throws {
        XCTAssertEqual(try Look(film: "kodak_portra_400").validated(in: catalog).paper, "kodak_portra_endura")
        XCTAssertEqual(try Look(film: "kodak_vision3_500t").validated(in: catalog).paper, "kodak_2383")
        XCTAssertNil(try Look(film: "kodak_kodachrome_64", paper: "kodak_portra_endura").validated(in: catalog).paper)
        XCTAssertEqual(Look(film: "kodak_kodachrome_64").helperPaper(in: catalog), "fujifilm_crystal_archive_typeii")
    }

    func testValidationRejectsBadLooks() {
        let bad = [
            Look(film: "kodak_nope"),
            Look(film: "kodak_portra_endura"),
            Look(film: "kodak_portra_400", paper: "kodak_ektar_100"),
            Look(film: "kodak_portra_400", formatLongEdgeMM: 5),
            Look(film: "kodak_portra_400", exposureEV: 6),
            Look(schema: 2, film: "kodak_portra_400"),
        ]
        for look in bad { XCTAssertThrowsError(try look.validated(in: catalog), "\(look)") }
    }

    /// The helper silently ignores unknown fields, so a typo here would change nothing and fail no render.
    func testEveryOverrideExistsInHelperDefaults() throws {
        for film in ["kodak_portra_400", "kodak_kodachrome_64"] {
            let look = try Look(film: film).validated(in: catalog)
            let paths = Array(look.overrides(lockedEV: 0, cropFraction: 1, outputSpace: "sRGB").keys)
                + Array(look.meteringOverrides().keys)
            for path in paths { XCTAssertTrue(catalog.defaults.contains(path: path), path) }
        }
    }

    func testExposureAndFormat() throws {
        let look = try Look(film: "kodak_portra_400", formatLongEdgeMM: 56, exposureEV: -0.5).validated(in: catalog)
        let fields = look.overrides(lockedEV: 1.25, cropFraction: 0.5, outputSpace: "sRGB")
        XCTAssertEqual(fields["camera.exposure_compensation_ev"], .number(0.75))
        XCTAssertEqual(fields["camera.film_format_mm"], .number(28))
        XCTAssertEqual(fields["camera.auto_exposure"], .bool(false))
        XCTAssertEqual(look.meteringOverrides()["camera.auto_exposure"], .bool(true))
    }

    func testMeteringMethods() {
        XCTAssertEqual(Metering.allCases.map(\.upstreamMethod), ["center_weighted", "average", "highlight_weighted"])
    }

    /// Our params equal the ones that matched upstream 28bf883 in Phase 0d (make_parity_params.py),
    /// apart from glare, which the parity run turned off so pixels compare.
    func testParamsMatchPhaseZeroParity() throws {
        let cases = [("negative", "kodak_portra_400"), ("slide", "kodak_kodachrome_64"), ("cine", "kodak_vision3_500t")]
        for (name, film) in cases {
            let look = try Look(film: film, grainActive: false).validated(in: catalog)
            var fields = look.overrides(lockedEV: 0.75, cropFraction: 1, outputSpace: "ProPhoto RGB")
            fields["film_render.glare.active"] = .bool(false)
            fields["print_render.glare.active"] = .bool(false)
            let params = Look.params(defaults: catalog.defaults, overrides: fields)
            XCTAssertEqual(params, try fixture("parity-params-\(name)"), name)
        }
    }
}
