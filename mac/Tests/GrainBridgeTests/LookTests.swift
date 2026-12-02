import Foundation
import XCTest
@testable import GrainBridge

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

    /// Every profile the helper ships; upstream 28bf883's colour profiles (dumped from reference/) keep their
    /// paper and slide flags and are the only ones marked upstream and colour.
    func testCatalogHasEveryStockAndMarksUpstreamColour() throws {
        XCTAssertEqual(catalog.films.count, 75)
        XCTAssertEqual(catalog.papers.count, 14)
        let upstream = try fixture("upstream-28bf883-colour-stocks").object
        XCTAssertEqual(Set(catalog.stocks.filter { $0.source == .upstream && !$0.isBW }.map(\.id)), Set(upstream.keys))
        for (id, flags) in upstream {
            let stock = try XCTUnwrap(catalog.stock(id), id)
            XCTAssertEqual(stock.isPaper, flags["paper"].bool, id)
            XCTAssertEqual(stock.isSlide, flags["slide"].bool, id)
        }
        XCTAssertEqual(catalog.stock("fujifilm_pro_160c")?.source, .negs)
        XCTAssertEqual(catalog.stock("cinestill_800t")?.source, .fotufilm)
        XCTAssertEqual(catalog.stock("ilford_hp5_plus")?.isBW, true)
    }

    func testValidationFillsAndDropsPaper() throws {
        XCTAssertEqual(try Look(film: "kodak_portra_400").validated(in: catalog).paper, "kodak_portra_endura")
        XCTAssertEqual(try Look(film: "kodak_vision3_500t").validated(in: catalog).paper, "kodak_2383")
        XCTAssertNil(try Look(film: "kodak_kodachrome_64", paper: "kodak_portra_endura").validated(in: catalog).paper)
        XCTAssertEqual(Look(film: "kodak_kodachrome_64").helperPaper(in: catalog), "fujifilm_crystal_archive_typeii")
    }

    /// B&W films print on B&W papers and colour films on colour ones; a paper of the wrong kind is replaced.
    func testBlackAndWhitePapers() throws {
        XCTAssertEqual(try Look(film: "ilford_hp5_plus").validated(in: catalog).paper, "ilford_mgrc_deluxe_grade2")
        XCTAssertEqual(try Look(film: "kodak_doublex").validated(in: catalog).paper, "kodak_2302", "no target print: B&W cine print")
        XCTAssertNil(try Look(film: "kodak_trix").validated(in: catalog).paper, "reversal Tri-X is a slide")
        XCTAssertEqual(try Look(film: "ilford_hp5_plus", paper: "kodak_portra_endura").validated(in: catalog).paper,
                       "ilford_mgrc_deluxe_grade2")
        XCTAssertEqual(try Look(film: "kodak_portra_400", paper: "kodak_2302").validated(in: catalog).paper, "kodak_portra_endura")
        for film in catalog.films {
            let paperIDs = catalog.papers(for: film).map(\.id)
            XCTAssertFalse(paperIDs.isEmpty, film.id)
            XCTAssertTrue(paperIDs.allSatisfy { catalog.stock($0)?.isBW == film.isBW }, film.id)
            if let paper = try Look(film: film.id).validated(in: catalog).paper {
                XCTAssertEqual(catalog.stock(paper)?.isBW, film.isBW, film.id)
            } else {
                XCTAssertTrue(film.isSlide, "\(film.id) is a negative without a paper")
            }
        }
    }

    /// B&W stocks carry their measured development times; only those with two or more offer a choice.
    func testDevelopmentTimesComeFromTheCatalog() throws {
        XCTAssertEqual(catalog.stock("ilford_hp5_plus")?.developmentTimes, [6.5, 9.5, 14])
        XCTAssertEqual(catalog.stock("kodak_2302")?.developmentTimes, [2, 3.5, 5, 7, 9])
        let choices = Set(catalog.stocks.filter(\.hasDevelopmentChoice).map(\.id))
        XCTAssertEqual(choices, ["fujifilm_acros_100_ii", "ilford_delta_3200", "ilford_fp4_plus", "ilford_hp5_plus",
                                 "kodak_tmax_100", "kodak_doublex", "kodak_2302"])
        XCTAssertFalse(try XCTUnwrap(catalog.stock("kodak_portra_400")).hasDevelopmentChoice)
    }

    /// A time the stock was not measured at goes back to the default: another film's, a colour stock's, a slide's.
    func testValidationKeepsOnlyTheStocksOwnTimes() throws {
        var look = Look(film: "ilford_hp5_plus", filmDevelopmentMinutes: 14)
        XCTAssertEqual(try look.validated(in: catalog).filmDevelopmentMinutes, 14)
        look.filmDevelopmentMinutes = 9  // FP4's, not HP5's
        XCTAssertNil(try look.validated(in: catalog).filmDevelopmentMinutes)
        XCTAssertNil(try Look(film: "kodak_portra_400", filmDevelopmentMinutes: 6.5).validated(in: catalog).filmDevelopmentMinutes)
        let doubleX = try Look(film: "kodak_doublex", filmDevelopmentMinutes: 9, printDevelopmentMinutes: 3.5).validated(in: catalog)
        XCTAssertEqual(doubleX.paper, "kodak_2302")
        XCTAssertEqual(doubleX.printDevelopmentMinutes, 3.5)
        let onMultigrade = try Look(film: "ilford_hp5_plus", paper: "ilford_mgrc_deluxe_grade2", printDevelopmentMinutes: 3.5)
            .validated(in: catalog)
        XCTAssertNil(onMultigrade.printDevelopmentMinutes, "2302's time is not Multigrade's")
    }

    /// The helper gets the times only when chosen; otherwise its defaults (null) stand.
    func testDevelopmentOverrides() {
        let plain = Look(film: "ilford_hp5_plus").overrides(lockedEV: 0, cropFraction: 1, outputSpace: "sRGB", film: nil)
        XCTAssertNil(plain["film_render.development_time"])
        XCTAssertNil(plain["print_render.development_time"])
        let chosen = Look(film: "kodak_doublex", paper: "kodak_2302", filmDevelopmentMinutes: 9, printDevelopmentMinutes: 3.5)
            .overrides(lockedEV: 0, cropFraction: 1, outputSpace: "sRGB", film: nil)
        XCTAssertEqual(chosen["film_render.development_time"], .number(9))
        XCTAssertEqual(chosen["print_render.development_time"], .number(3.5))
        XCTAssertNil(Look(film: "kodak_doublex", filmDevelopmentMinutes: 9).meteringOverrides()["film_render.development_time"],
                     "development does not change the metered exposure")
    }

    /// Looks, presets and render records saved before development times existed still decode, at the defaults.
    func testOlderLooksDecode() throws {
        let old = #"{"schema":1,"film":"ilford_hp5_plus","paper":"ilford_mgrc_deluxe_grade2","formatLongEdgeMM":36,"exposureEV":0,"grainActive":true,"metering":"subject"}"#
        let look = try JSONDecoder().decode(Look.self, from: Data(old.utf8))
        XCTAssertNil(look.filmDevelopmentMinutes)
        XCTAssertNil(look.printDevelopmentMinutes)
        let chosen = Look(film: "ilford_hp5_plus", filmDevelopmentMinutes: 14)
        XCTAssertEqual(try JSONDecoder().decode(Look.self, from: JSONEncoder().encode(chosen)), chosen)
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
        let doubleX = Look(film: "kodak_doublex", paper: "kodak_2302", filmDevelopmentMinutes: 9, printDevelopmentMinutes: 3.5)
        for look in try [Look(film: "kodak_portra_400"), Look(film: "kodak_kodachrome_64"), doubleX].map({ try $0.validated(in: catalog) }) {
            let paths = Array(look.overrides(lockedEV: 0, cropFraction: 1, outputSpace: "sRGB", film: nil).keys)
                + Array(look.meteringOverrides().keys)
            for path in paths { XCTAssertTrue(catalog.defaults.contains(path: path), path) }
        }
    }

    func testExposureAndFormat() throws {
        let look = try Look(film: "kodak_portra_400", formatLongEdgeMM: 56, exposureEV: -0.5).validated(in: catalog)
        let fields = look.overrides(lockedEV: 1.25, cropFraction: 0.5, outputSpace: "sRGB", film: nil)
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
            var fields = look.overrides(lockedEV: 0.75, cropFraction: 1, outputSpace: "ProPhoto RGB", film: nil)
            fields["film_render.glare.active"] = .bool(false)
            fields["print_render.glare.active"] = .bool(false)
            let params = Look.params(defaults: catalog.defaults, overrides: fields)
            XCTAssertEqual(params, try fixture("parity-params-\(name)"), name)
        }
    }

    /// ⌘[ and ⌘] step through the papers a film can print on, wrapping, each at its default development.
    func testSteppingPaperWraps() throws {
        let portra = try XCTUnwrap(catalog.stock("kodak_portra_400"))
        let papers = catalog.papers(for: portra).map(\.id)
        var look = try Look(film: "kodak_portra_400").validated(in: catalog)
        look.printDevelopmentMinutes = 2
        let start = try XCTUnwrap(papers.firstIndex(of: try XCTUnwrap(look.paper)))
        let next = look.steppingPaper(by: 1, in: catalog)
        XCTAssertEqual(next.paper, papers[(start + 1) % papers.count])
        XCTAssertNil(next.printDevelopmentMinutes)
        XCTAssertEqual(look.steppingPaper(by: -1, in: catalog).paper, papers[(start - 1 + papers.count) % papers.count])
        XCTAssertEqual(look.steppingPaper(by: papers.count, in: catalog).paper, look.paper)
    }

    func testSteppingPaperLeavesSlides() throws {
        let look = try Look(film: "kodak_kodachrome_64").validated(in: catalog)
        XCTAssertEqual(look.steppingPaper(by: 1, in: catalog), look)
    }

    func testFormatsAreTheThreeLongEdges() {
        XCTAssertEqual(Look.formats.map(\.longEdgeMM), [36, 56, 70])
    }

    /// Compare papers: the target print first, then papers of the film's kind, cine prints last unless the film
    /// prints on one; at most one grid's worth.
    func testComparePapersOrder() throws {
        let portra = try catalog.comparePapers(for: XCTUnwrap(catalog.stock("kodak_portra_400")))
        XCTAssertEqual(portra, ["kodak_portra_endura", "fujifilm_crystal_archive_typeii", "kodak_ektacolor_edge", "kodak_endura_premier"])
        let vision = try catalog.comparePapers(for: XCTUnwrap(catalog.stock("kodak_vision3_500t")))
        XCTAssertEqual(vision.first, "kodak_2383")
        XCTAssertEqual(vision.count, BridgeModel.maxSnapshots)
        XCTAssertTrue(vision.allSatisfy { catalog.stock($0)?.isCinePrint == true })
    }

    func testComparePapersBW() throws {
        XCTAssertEqual(try catalog.comparePapers(for: XCTUnwrap(catalog.stock("ilford_hp5_plus"))),
                       ["ilford_mgrc_deluxe_grade2", "kodak_2302"])
        XCTAssertEqual(try catalog.comparePapers(for: XCTUnwrap(catalog.stock("kodak_kodachrome_64"))), [], "slides print on nothing")
    }
}
