import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import GrainBridge

/// Stocks Grain Bridge builds itself from datasheets (`stocks/`, CLAUDE.md non-negotiable 1).
final class OwnStocksTests: XCTestCase {
    private let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../..").standardized
    private var stocks: URL { repo.appendingPathComponent("stocks") }
    private let tmax400 = "kodak_tmax_400"

    /// The helper's catalog entry as it reports a stock it has no grain preset for: upstream's schema grain.
    private func helperCatalog() -> JSONValue {
        .object(["defaults": .object([:]), "color_filters": .array([]), "profiles": .array([.object([
            "id": .string(tmax400), "name": .string("Kodak T-MAX 400 (experimental)"), "bw": .bool(true),
            "paper": .bool(false), "positive": .bool(false), "cine_print": .bool(false),
            "target_print": .string("ilford_mgrc_deluxe_grade2"), "development_times": .array([6, 8, 11].map { .number($0) }),
            "grain": .object(["rms_granularity": .array(Array(repeating: .number(6), count: 3))]),
        ])])])
    }

    private func numbers(_ values: [Double]) -> JSONValue { .array(values.map { .number($0) }) }

    func testRecipesLoadFromTheStocksFolder() throws {
        let own = Catalog.ownStocks(in: stocks)
        XCTAssertEqual(own[tmax400]?["grain.rms_granularity"], numbers([10]))
    }

    func testNoStocksFolderMeansNoOwnStocks() {
        XCTAssertTrue(Catalog.ownStocks(in: repo.appendingPathComponent("no-such-folder")).isEmpty)
    }

    func testOwnStockIsMarkedGrainBridgeWithTheSheetsGrain() throws {
        let catalog = Catalog(helperCatalog(), ownStocks: Catalog.ownStocks(in: stocks))
        let film = try XCTUnwrap(catalog.stock(tmax400))
        XCTAssertEqual(film.source, .grainBridge)
        XCTAssertEqual(film.rmsGranularity, [10, 10, 10], "the sheet's figure, not the helper's schema default")
    }

    /// The helper has no grain preset for our stocks, so every render sends the recipe's, in three lanes.
    func testRendersSendTheRecipesGrain() throws {
        let catalog = Catalog(helperCatalog(), ownStocks: Catalog.ownStocks(in: stocks))
        let film = try XCTUnwrap(catalog.stock(tmax400))
        var look = Look(film: tmax400)
        var fields = look.overrides(lockedEV: 0, cropFraction: 1, outputSpace: "sRGB", film: film)
        XCTAssertEqual(fields["film_render.grain.rms_granularity"], numbers([10, 10, 10]))
        XCTAssertEqual(fields["film_render.grain.uniformity"], numbers([0.6, 0.6, 0.6]))
        XCTAssertEqual(fields["film_render.grain.density_min"], numbers([0.01, 0.01, 0.01]))
        XCTAssertEqual(fields["film_render.grain.particle_scale_sublayers"], numbers([1, 0.4, 0.25]))

        look.character = FilmCharacter(grainAmount: 2)
        fields = look.overrides(lockedEV: 0, cropFraction: 1, outputSpace: "sRGB", film: film)
        XCTAssertEqual(fields["film_render.grain.rms_granularity"], numbers([20, 20, 20]), "Grain amount scales the sheet's figure")
    }

    func testUpstreamStocksSendNoGrain() throws {
        let film = Stock(id: "kodak_portra_400", name: "Portra 400", isPaper: false, isSlide: false, isCinePrint: false,
                         isBW: false, source: .upstream, targetPrint: nil)
        let fields = Look(film: film.id).overrides(lockedEV: 0, cropFraction: 1, outputSpace: "sRGB", film: film)
        XCTAssertNil(fields["film_render.grain.uniformity"])
    }

    /// The real helper loads the profile next to Negs' and renders it with the recipe's grain.
    func testHelperRendersOwnStockWithItsGrain() async throws {
        let helper = repo.appendingPathComponent("vendor/negs/target/release/spektrafilm-native")
        try XCTSkipUnless(FileManager.default.isExecutableFile(atPath: helper.path), "helper not built")
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("own-stocks-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: work) }
        let negs = repo.appendingPathComponent("vendor/negs/data")
        let data = work.appendingPathComponent("data")
        try fm.createDirectory(at: data.appendingPathComponent("profiles"), withIntermediateDirectories: true)
        for folder in ["luts", "filters"] {
            try fm.createSymbolicLink(at: data.appendingPathComponent(folder), withDestinationURL: negs.appendingPathComponent(folder))
        }
        for profile in try fm.contentsOfDirectory(atPath: negs.appendingPathComponent("profiles").path) {
            try fm.createSymbolicLink(at: data.appendingPathComponent("profiles/\(profile)"),
                                      withDestinationURL: negs.appendingPathComponent("profiles/\(profile)"))
        }
        try fm.copyItem(at: stocks.appendingPathComponent("\(tmax400)/\(tmax400).json"),
                        to: data.appendingPathComponent("profiles/\(tmax400).json"))

        let engine = EngineClient(paths: EnginePaths(helper: helper, data: data), logURL: work.appendingPathComponent("engine.log"))
        defer { engine.stop() }
        let catalog = Catalog(try await engine.catalog(), ownStocks: Catalog.ownStocks(in: stocks))
        let film = try XCTUnwrap(catalog.stock(tmax400))
        XCTAssertEqual(film.source, .grainBridge)
        XCTAssertEqual(film.developmentTimes, [6, 8, 11])

        let input = work.appendingPathComponent("gray.tif")
        let context = try XCTUnwrap(CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(gray: 0.5, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(input as CFURL, UTType.tiff.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))

        let look = try Look(film: tmax400).validated(in: catalog)
        let overrides = look.overrides(lockedEV: 0, cropFraction: 1, outputSpace: "sRGB", film: film)
        _ = try await engine.request([
            "command": .string("render"), "input": .string(input.path), "film": .string(tmax400),
            "paper": .string(look.helperPaper(in: catalog)),
            "params": Look.params(defaults: catalog.defaults, overrides: overrides),
            "limit_preview": .bool(false), "preview_path": .string(work.appendingPathComponent("frame.rgba").path),
        ])
    }
}
