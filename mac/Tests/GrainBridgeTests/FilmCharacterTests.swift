import Foundation
import XCTest
@testable import GrainBridge

final class FilmCharacterTests: XCTestCase {
    private var catalog: Catalog!

    override func setUpWithError() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "Fixtures/helper-8cff4c2/catalog_full", withExtension: "json"))
        catalog = Catalog(try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: url)))
    }

    private func overrides(_ look: Look, lockedEV: Double = 0) -> [String: JSONValue] {
        look.overrides(lockedEV: lockedEV, cropFraction: 1, outputSpace: "sRGB", film: catalog.stock(look.film))
    }

    /// A look saved by 0.2.0 has no character or strength, and its overrides are exactly today's.
    func testOldLookJSONGivesTodaysOverrides() throws {
        let json = #"{"schema":1,"film":"kodak_portra_400","paper":"kodak_portra_endura","formatLongEdgeMM":36,"exposureEV":0,"grainActive":true,"metering":"subject"}"#
        let look = try JSONDecoder().decode(Look.self, from: Data(json.utf8))
        XCTAssertNil(look.character)
        XCTAssertNil(look.strength)
        let withFilm = overrides(look, lockedEV: 1)
        XCTAssertEqual(withFilm, look.overrides(lockedEV: 1, cropFraction: 1, outputSpace: "sRGB", film: nil))
        XCTAssertNil(withFilm["film_render.halation.halation_amount"])
        XCTAssertEqual(withFilm["camera.exposure_compensation_ev"], .number(1))
    }

    func testCharacterOverridesOnColourNegative() throws {
        var look = Look(film: "kodak_portra_400", paper: "kodak_portra_endura")
        look.character = FilmCharacter(halation: 2, glow: 0.5, colourSeparation: 0, grainAmount: 2, diffusion: 0.3,
                                       cameraFilter: nil, printYShift: 10, printMShift: -5)
        let fields = overrides(look)
        XCTAssertEqual(fields["film_render.halation.halation_amount"], .number(2))
        XCTAssertEqual(fields["film_render.halation.scatter_amount"], .number(0.5))
        XCTAssertEqual(fields["film_render.dir_couplers.amount"], .number(0))
        XCTAssertEqual(fields["film_render.grain.rms_granularity"], .array([.number(9), .number(9), .number(9)]))
        XCTAssertEqual(fields["camera.diffusion_filter.active"], .bool(true))
        XCTAssertEqual(fields["camera.diffusion_filter.strength"], .number(0.3))
        XCTAssertEqual(fields["enlarger.y_filter_shift"], .number(10))
        XCTAssertEqual(fields["enlarger.m_filter_shift"], .number(-5))
    }

    func testDiffusionZeroIsOff() {
        var look = Look(film: "kodak_portra_400", paper: "kodak_portra_endura")
        look.character = FilmCharacter(diffusion: 0)
        XCTAssertTrue(overrides(look).keys.allSatisfy { !$0.hasPrefix("camera.diffusion_filter") })
    }

    func testBWFilterAddsFilterFactor() throws {
        var look = Look(film: "ilford_fp4_plus")
        look.character = FilmCharacter(cameraFilter: "hoya_r1")
        let fields = overrides(look, lockedEV: 1)
        XCTAssertEqual(fields["camera.color_filter"], .string("hoya_r1"))
        XCTAssertEqual(fields["camera.exposure_compensation_ev"]?.double ?? 0, 1 + 3.3, accuracy: 1e-9)
    }

    func testCatalogReadsFiltersAndGrain() {
        XCTAssertEqual(catalog.colorFilters.map(\.id), ["hoya_x1", "hoya_x0", "hoya_y2", "hoya_ya3", "hoya_r1"])
        XCTAssertEqual(catalog.colorFilters.last?.name, "Red")
        XCTAssertEqual(catalog.stock("ilford_fp4_plus")?.colorFilterStops["hoya_r1"], 3.3)
        XCTAssertEqual(catalog.stock("kodak_portra_400")?.rmsGranularity, [4.5, 4.5, 4.5])
    }

    func testValidationRejectsOutOfRangeCharacter() {
        let bad: [FilmCharacter] = [FilmCharacter(halation: 2.5), FilmCharacter(grainAmount: 0.4),
                                    FilmCharacter(printYShift: 21), FilmCharacter(diffusion: 1.1)]
        for character in bad {
            var look = Look(film: "kodak_portra_400")
            look.character = character
            XCTAssertThrowsError(try look.validated(in: catalog), "\(character)")
        }
        var look = Look(film: "kodak_portra_400")
        look.strength = 1.2
        XCTAssertThrowsError(try look.validated(in: catalog))
    }

    /// An unknown filter is dropped; a known one stays even on a colour film, where it is not sent.
    func testValidationDropsUnknownFilter() throws {
        var look = Look(film: "ilford_fp4_plus")
        look.character = FilmCharacter(cameraFilter: "nope")
        XCTAssertNil(try look.validated(in: catalog).character?.cameraFilter)
        look = Look(film: "kodak_portra_400")
        look.character = FilmCharacter(cameraFilter: "hoya_r1")
        XCTAssertEqual(try look.validated(in: catalog).character?.cameraFilter, "hoya_r1")
    }

    /// A label reset clears one field; when none is left the look has no character, so Reset, pins and the
    /// thumbnail key see a plain look.
    func testEmptyCharacterBecomesNil() throws {
        var look = Look(film: "kodak_portra_400")
        look.character = FilmCharacter()
        XCTAssertNil(try look.validated(in: catalog).character)
    }

    func testMeteringIgnoresCharacter() {
        var look = Look(film: "kodak_portra_400", paper: "kodak_portra_endura")
        let plain = look.meteringOverrides()
        look.character = FilmCharacter(halation: 2, glow: 2, colourSeparation: 2, grainAmount: 2, diffusion: 1,
                                       cameraFilter: "hoya_r1", printYShift: 20, printMShift: 20)
        XCTAssertEqual(look.meteringOverrides(), plain)
    }

    /// A filter set on a B&W film stays in the look on a colour film, unsent, and is sent again back on B&W.
    func testFilterKeptAcrossColourFilm() throws {
        var look = Look(film: "ilford_fp4_plus")
        look.character = FilmCharacter(cameraFilter: "hoya_r1")
        look.film = "kodak_portra_400"
        look = try look.validated(in: catalog)
        XCTAssertEqual(look.character?.cameraFilter, "hoya_r1")
        XCTAssertNil(overrides(look)["camera.color_filter"])
        look.film = "ilford_fp4_plus"
        look = try look.validated(in: catalog)
        XCTAssertEqual(overrides(look)["camera.color_filter"], .string("hoya_r1"))
    }

    func testPrintShiftKeptAcrossBWAndSlide() throws {
        for film in ["ilford_hp5_plus", "kodak_kodachrome_64"] {
            var look = Look(film: "kodak_portra_400", paper: "kodak_portra_endura")
            look.character = FilmCharacter(printYShift: 10)
            look.film = film
            look = try look.validated(in: catalog)
            XCTAssertEqual(look.character?.printYShift, 10, film)
            XCTAssertNil(overrides(look)["enlarger.y_filter_shift"], film)
        }
    }

    func testSavedLookKeepsCharacterAndStrength() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "film-character-tests"))
        defer { defaults.removePersistentDomain(forName: "film-character-tests") }
        var look = Look(film: "kodak_portra_400", exposureEV: 1)
        look.character = FilmCharacter(halation: 1.5)
        look.strength = 0.7
        look.save(to: defaults)
        let saved = try XCTUnwrap(Look.saved(from: defaults))
        XCTAssertEqual(saved.character, look.character)
        XCTAssertEqual(saved.strength, 0.7)
        XCTAssertEqual(saved.exposureEV, 0)
    }

    private func key(_ character: FilmCharacter?) -> BridgeModel.ThumbnailKey {
        BridgeModel.ThumbnailKey(input: URL(fileURLWithPath: "/tmp/a.tif"), whiteBalance: nil, ev: 0, exposureEV: 0,
                                 character: character?.thumbnailVisible)
    }

    func testThumbnailKeyChangesWithVisibleCharacter() {
        XCTAssertNotEqual(key(nil), key(FilmCharacter(printYShift: 5)))
        XCTAssertNotEqual(key(nil), key(FilmCharacter(cameraFilter: "hoya_r1")))
        XCTAssertNotEqual(key(nil), key(FilmCharacter(colourSeparation: 0)))
    }

    /// Grain, glow, halation and diffusion don't show at 120 px; changing them must not redraw 75 thumbnails.
    func testThumbnailKeyIgnoresInvisibleCharacter() {
        XCTAssertEqual(key(nil), key(FilmCharacter(halation: 2, glow: 2, grainAmount: 2, diffusion: 1)))
    }

    @MainActor func testThumbnailLookDropsInvisibleEffects() throws {
        let model = BridgeModel(defaults: try XCTUnwrap(UserDefaults(suiteName: "film-character-thumbs")))
        var look = Look(film: "kodak_portra_400", formatLongEdgeMM: 70)
        look.strength = 0.5
        look.character = FilmCharacter(halation: 2, glow: 2, colourSeparation: 0.5, grainAmount: 2, diffusion: 1,
                                       printYShift: 5)
        model.look = look
        let thumb = model.thumbnailLook(for: try XCTUnwrap(catalog.stock("kodak_ektar_100")), in: catalog)
        XCTAssertFalse(thumb.grainActive)
        XCTAssertEqual(thumb.formatLongEdgeMM, Look.defaultFormatLongEdgeMM)
        XCTAssertNil(thumb.strength)
        XCTAssertEqual(thumb.character, FilmCharacter(colourSeparation: 0.5, printYShift: 5))
    }

    func testTitle() {
        var look = Look(film: "kodak_portra_400", paper: "kodak_portra_endura")
        look.exposureEV = 0.5
        XCTAssertEqual(look.title(in: catalog), "Kodak Portra 400 on Kodak Professional Portra Endura, +0.5 EV")
        XCTAssertEqual(Look(film: "kodak_kodachrome_64").title(in: catalog), "Kodak Kodachrome 64")
    }

    /// Preset and recent thumbnails keep their own paper; only the effects a thumbnail can't show go.
    func testThumbnailRuledKeepsPaperAndDevelopment() {
        var look = Look(film: "ilford_hp5_plus", paper: "kodak_2302", formatLongEdgeMM: 70)
        look.filmDevelopmentMinutes = 9.5
        look.character = FilmCharacter(halation: 2, cameraFilter: "hoya_r1")
        let ruled = look.thumbnailRuled
        XCTAssertEqual(ruled.paper, "kodak_2302")
        XCTAssertEqual(ruled.filmDevelopmentMinutes, 9.5)
        XCTAssertFalse(ruled.grainActive)
        XCTAssertEqual(ruled.formatLongEdgeMM, Look.defaultFormatLongEdgeMM)
        XCTAssertEqual(ruled.character, FilmCharacter(cameraFilter: "hoya_r1"))
    }

    /// Grid captions lead with what differs between the cells, so a paper comparison names the paper first.
    func testGridCaptionLeadsWithWhatDiffers() {
        let papers = ["kodak_portra_endura", "kodak_ektacolor_edge"].map { Look(film: "kodak_portra_400", paper: $0) }
        let caption = papers[0].gridCaption(in: catalog, among: papers)
        XCTAssertEqual(caption.primary, "Kodak Professional Portra Endura")
        XCTAssertEqual(caption.secondary, "Kodak Portra 400")

        var brighter = papers[0]
        brighter.exposureEV = 0.5
        let films = [papers[0], Look(film: "kodak_ektar_100", paper: "kodak_portra_endura"), brighter]
        let mixed = brighter.gridCaption(in: catalog, among: films)
        XCTAssertEqual(mixed.primary, "Kodak Portra 400 · +0.5 EV")
        XCTAssertEqual(mixed.secondary, "Kodak Professional Portra Endura")

        let alone = papers[0].gridCaption(in: catalog, among: [papers[0]])
        XCTAssertEqual(alone.primary, "Kodak Portra 400", "nothing to compare: the film leads")
        XCTAssertEqual(alone.secondary, "Kodak Professional Portra Endura")
    }
}
