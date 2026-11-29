// Port of worker/sfworker/looks.py, moved to the Negs helper's params (Phase 0, 2026-11-25). The originals are in commit ebfb0c9.
import Foundation

/// How the starting exposure is metered (upstream's `auto_exposure_method`).
/// "highlights" protects bright areas and makes the rest of the image darker.
enum Metering: String, Codable, CaseIterable {
    case subject, balanced, highlights

    var upstreamMethod: String {
        switch self {
        case .subject: "center_weighted"
        case .balanced: "average"
        case .highlights: "highlight_weighted"
        }
    }
}

/// The user's choice of film, paper and settings. Only these fields reach the engine.
struct Look: Codable, Equatable {
    static let schema = 1
    static let exposureRangeEV = -5.0...5.0
    static let formatRangeMM = 10.0...200.0
    static let defaultFormatLongEdgeMM = 36.0 // 135 film

    var schema = Look.schema
    var film: String
    /// nil for slides, which skip the print step.
    var paper: String?
    var formatLongEdgeMM = Look.defaultFormatLongEdgeMM
    var exposureEV = 0.0
    var grainActive = true
    var metering = Metering.subject
    /// Minutes the film and the paper develop, from the stock's measured times; nil is the stock's default.
    /// Only B&W stocks have a choice. Optional, so looks saved before these existed still decode.
    var filmDevelopmentMinutes: Double?
    var printDevelopmentMinutes: Double?

    /// A cleaned copy: a missing paper, or one of the wrong kind (colour for B&W or the reverse), becomes the
    /// film's default paper; slides lose theirs.
    func validated(in catalog: Catalog) throws -> Look {
        guard schema == Look.schema else { throw EngineError(message: "Unsupported look schema \(schema)") }
        guard let stock = catalog.stock(film), !stock.isPaper else { throw EngineError(message: "Unknown film: \(film)") }
        var look = self
        // An unknown paper id stays, so the check below reports it.
        let isWrongKind = paper.flatMap(catalog.stock).map { $0.isPaper && $0.isBW != stock.isBW } ?? false
        look.paper = stock.isSlide ? nil : (paper == nil || isWrongKind ? catalog.defaultPaper(for: stock) : paper)
        if let paper = look.paper, catalog.stock(paper)?.isPaper != true {
            throw EngineError(message: "Unknown paper: \(paper)")
        }
        // A time the stock was not measured at (another film's, a colour stock, a slide) is the default again.
        if let minutes = filmDevelopmentMinutes, !stock.developmentTimes.contains(minutes) { look.filmDevelopmentMinutes = nil }
        let paperTimes = look.paper.flatMap(catalog.stock)?.developmentTimes ?? []
        if let minutes = printDevelopmentMinutes, !paperTimes.contains(minutes) { look.printDevelopmentMinutes = nil }
        guard Look.formatRangeMM.contains(formatLongEdgeMM) else {
            throw EngineError(message: "Film format out of range: \(formatLongEdgeMM)")
        }
        guard Look.exposureRangeEV.contains(exposureEV) else {
            throw EngineError(message: "Exposure out of range: \(exposureEV)")
        }
        return look
    }

    /// The helper's `paper` argument. It needs one even for slides, where the route skips printing.
    func helperPaper(in catalog: Catalog) -> String {
        paper ?? catalog.papers.first { !$0.isCinePrint && !$0.isBW && $0.source == .upstream }?.id ?? ""
    }

    /// Fields set on top of the helper's defaults. Exposure model (HANDOFF Decision log, Step 3):
    /// auto exposure off and print compensation off, so camera EV is a brightness control and the
    /// locked EV reproduces upstream's auto exposure.
    func overrides(lockedEV: Double, cropFraction: Double, outputSpace: String) -> [String: JSONValue] {
        var fields = Look.parityOverrides(isSlide: paper == nil)
        fields["io.output_color_space"] = .string(outputSpace)
        fields["camera.auto_exposure"] = .bool(false)
        fields["camera.exposure_compensation_ev"] = .number(lockedEV + exposureEV)
        fields["camera.film_format_mm"] = .number(formatLongEdgeMM * cropFraction)
        fields["film_render.grain.active"] = .bool(grainActive)
        if let filmDevelopmentMinutes { fields["film_render.development_time"] = .number(filmDevelopmentMinutes) }
        if let printDevelopmentMinutes { fields["print_render.development_time"] = .number(printDevelopmentMinutes) }
        return fields
    }

    /// The look with each stock at its default development, for another film's thumbnail.
    var atDefaultDevelopment: Look {
        var look = self
        look.filmDevelopmentMinutes = nil
        look.printDevelopmentMinutes = nil
        return look
    }

    /// Fields for the render that measures the locked EV: upstream's own metering inside the engine,
    /// read back from `film_histogram.ev` (Forest's call, Phase 0e).
    func meteringOverrides() -> [String: JSONValue] {
        var fields = Look.parityOverrides(isSlide: paper == nil)
        fields["camera.auto_exposure"] = .bool(true)
        fields["camera.auto_exposure_method"] = .string(metering.upstreamMethod)
        fields["camera.exposure_compensation_ev"] = .number(0)
        fields["film_render.grain.active"] = .bool(false)
        return fields
    }

    static func params(defaults: JSONValue, overrides: [String: JSONValue]) -> JSONValue {
        var params = defaults
        for (path, value) in overrides { params[path] = value }
        return params
    }

    /// Settings that make the helper match upstream 28bf883 to mean ΔE00 0.0001 (Phase 0d).
    /// Negs' own defaults (`auto` input, `guard`, `via_d65`) differ from upstream on purpose.
    private static func parityOverrides(isSlide: Bool) -> [String: JSONValue] {
        [
            "io.input_interpretation": .object(["mode": .string("manual")]),
            "io.input_color_space": .string("ProPhoto RGB"),
            "io.input_cctf_decoding": .bool(true),
            "io.output_cctf_encoding": .bool(true),
            "io.scan_film": .bool(isSlide),
            "workflow.route": .string(isSlide ? "input > film > scan" : "input > film > print > scan"),
            "enlarger.print_exposure_compensation": .bool(false),
            "settings.spectral_boundary": .string("upstream"),
            "settings.output_adaptation": .string("direct"),
            "settings.use_enlarger_lut": .bool(false),
            "settings.use_scanner_lut": .bool(false),
            // Fast stats makes grain non-repeatable (HANDOFF 6f).
            "settings.use_fast_stats": .bool(false),
        ]
    }
}

extension Look {
    private static let defaultsKey = "look"

    /// Keeps the film, paper, format, metering and grain, so the next launch starts where this one ended.
    /// Exposure belongs to one image, so it is not kept.
    func save(to defaults: UserDefaults = .standard) {
        var kept = self
        kept.exposureEV = 0
        if let data = try? JSONEncoder().encode(kept) { defaults.set(data, forKey: Self.defaultsKey) }
    }

    /// The last saved look, or nil when there is none or it no longer decodes.
    static func saved(from defaults: UserDefaults = .standard) -> Look? {
        defaults.data(forKey: defaultsKey).flatMap { try? JSONDecoder().decode(Look.self, from: $0) }
    }
}
