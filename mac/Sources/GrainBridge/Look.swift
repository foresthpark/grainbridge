// Port of worker/sfworker/looks.py, moved to the Negs helper's params (Phase 0, 2026-11-25). The originals are in commit ebfb0c9.
import Foundation

/// How the starting exposure is metered (upstream's `auto_exposure_method`).
/// "highlights" protects bright areas and makes the rest of the image darker.
enum Metering: String, Codable, CaseIterable, Hashable {
    case subject, balanced, highlights

    var upstreamMethod: String {
        switch self {
        case .subject: "center_weighted"
        case .balanced: "average"
        case .highlights: "highlight_weighted"
        }
    }
}

/// Upstream's own controls beyond film, paper and exposure (IMPLEMENTATION Step 26). nil is the physical default,
/// so a look without them renders exactly as before. Multipliers are relative to each stock's own physics.
struct FilmCharacter: Codable, Hashable {
    static let multiplierRange = 0.0...2.0
    static let grainAmountRange = 0.5...2.0
    static let printShiftRange = -20.0...20.0
    static let diffusionRange = 0.0...1.0

    var halation: Double?
    var glow: Double?
    var colourSeparation: Double?
    var grainAmount: Double?
    var diffusion: Double?
    /// A catalog filter key. Only B&W films use it; it stays set, unsent, on colour films.
    var cameraFilter: String?
    /// Enlarger filtration in Kodak CC units. Only colour films on a paper use it.
    var printYShift: Double?
    var printMShift: Double?

    func validate() throws {
        let checks: [(String, Double?, ClosedRange<Double>)] = [
            ("Halation", halation, Self.multiplierRange), ("Glow", glow, Self.multiplierRange),
            ("Colour separation", colourSeparation, Self.multiplierRange), ("Grain amount", grainAmount, Self.grainAmountRange),
            ("Diffusion", diffusion, Self.diffusionRange), ("Print colour Y", printYShift, Self.printShiftRange),
            ("Print colour M", printMShift, Self.printShiftRange),
        ]
        for (name, value, range) in checks {
            if let value, !range.contains(value) { throw EngineError(message: "\(name) out of range: \(value)") }
        }
    }

    /// Fields for `film` on `paper` (nil for slides). Hidden controls are not sent.
    func overrides(film: Stock, hasPaper: Bool) -> [String: JSONValue] {
        var fields: [String: JSONValue] = [:]
        if let halation { fields["film_render.halation.halation_amount"] = .number(halation) }
        if let glow { fields["film_render.halation.scatter_amount"] = .number(glow) }
        if let colourSeparation { fields["film_render.dir_couplers.amount"] = .number(colourSeparation) }
        if let grainAmount, let rms = film.rmsGranularity {
            fields["film_render.grain.rms_granularity"] = .array(rms.map { .number($0 * grainAmount) })
        }
        if let diffusion, diffusion > 0 {
            fields["camera.diffusion_filter.active"] = .bool(true)
            fields["camera.diffusion_filter.strength"] = .number(diffusion)
        }
        if let cameraFilter, film.isBW { fields["camera.color_filter"] = .string(cameraFilter) }
        if hasPaper, !film.isBW {
            if let printYShift { fields["enlarger.y_filter_shift"] = .number(printYShift) }
            if let printMShift { fields["enlarger.m_filter_shift"] = .number(printMShift) }
        }
        return fields
    }

    /// The fields a 120 px thumbnail can show: colour, not grain, glow or diffusion. nil when none is set.
    var thumbnailVisible: FilmCharacter? {
        let visible = FilmCharacter(colourSeparation: colourSeparation, cameraFilter: cameraFilter,
                                    printYShift: printYShift, printMShift: printMShift)
        return visible == FilmCharacter() ? nil : visible
    }

    /// Stops the camera filter costs on `film`, added to the exposure the way a photographer opens up.
    func filterStops(on film: Stock) -> Double {
        guard film.isBW, let cameraFilter else { return 0 }
        return film.colorFilterStops[cameraFilter] ?? 0
    }
}

/// The user's choice of film, paper and settings. Only these fields reach the engine.
struct Look: Codable, Hashable {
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
    /// Optional, so looks saved before 0.3.0 still decode.
    var character: FilmCharacter?
    /// 0…1 blend of the film over the original; nil is 1. Grain Bridge blends, the helper never sees it,
    /// and only for TIFFs a host handed over (IMPLEMENTATION Step 27).
    var strength: Double?
    static let strengthRange = 0.0...1.0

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
        try character?.validate()
        if let strength, !Look.strengthRange.contains(strength) { throw EngineError(message: "Strength out of range: \(strength)") }
        if let filter = character?.cameraFilter, !catalog.colorFilters.contains(where: { $0.id == filter }) {
            look.character?.cameraFilter = nil
        }
        if look.character == FilmCharacter() { look.character = nil }
        return look
    }

    /// The helper's `paper` argument. It needs one even for slides, where the route skips printing.
    func helperPaper(in catalog: Catalog) -> String {
        paper ?? catalog.papers.first { !$0.isCinePrint && !$0.isBW && $0.source == .upstream }?.id ?? ""
    }

    /// Fields set on top of the helper's defaults. Exposure model (HANDOFF Decision log, Step 3):
    /// auto exposure off and print compensation off, so camera EV is a brightness control and the
    /// locked EV reproduces upstream's auto exposure.
    /// `film` is the look's film stock; nil leaves out the film character (the unrendered original).
    func overrides(lockedEV: Double, cropFraction: Double, outputSpace: String, film: Stock?) -> [String: JSONValue] {
        var fields = Look.parityOverrides(isSlide: paper == nil)
        let filterStops = film.flatMap { film in character?.filterStops(on: film) } ?? 0
        fields["io.output_color_space"] = .string(outputSpace)
        fields["camera.auto_exposure"] = .bool(false)
        fields["camera.exposure_compensation_ev"] = .number(lockedEV + exposureEV + filterStops)
        fields["camera.film_format_mm"] = .number(formatLongEdgeMM * cropFraction)
        fields["film_render.grain.active"] = .bool(grainActive)
        if let film { fields.merge(film.grainOverrides) { $1 } }
        if let filmDevelopmentMinutes { fields["film_render.development_time"] = .number(filmDevelopmentMinutes) }
        if let printDevelopmentMinutes { fields["print_render.development_time"] = .number(printDevelopmentMinutes) }
        if let film, let character { fields.merge(character.overrides(film: film, hasPaper: paper != nil)) { $1 } }
        return fields
    }

    /// "Film on Paper, +0.5 EV": the name the compare grid, recent looks and grid export show.
    func title(in catalog: Catalog?) -> String {
        let (filmName, paperName, ev) = names(in: catalog)
        return [filmName, paperName].compactMap { $0 }.joined(separator: " on ") + (ev.map { ", " + $0 } ?? "")
    }

    /// The film's and paper's catalog names, and the exposure offset when there is one.
    private func names(in catalog: Catalog?) -> (film: String, paper: String?, ev: String?) {
        (catalog?.stock(film)?.name ?? film, paper.flatMap { catalog?.stock($0)?.name },
         exposureEV == 0 ? nil : String(format: "%+.1f EV", exposureEV))
    }

    /// A compare grid caption: first what differs between the grid's looks (the paper, in a paper comparison), then
    /// the rest on a second line. With nothing to compare, the film leads.
    func gridCaption(in catalog: Catalog?, among looks: [Look]) -> (primary: String, secondary: String) {
        let (filmName, paperName, ev) = names(in: catalog)
        let differs = (film: Set(looks.map(\.film)).count > 1, paper: Set(looks.map(\.paper)).count > 1,
                       ev: Set(looks.map(\.exposureEV)).count > 1)
        var primary = [differs.film ? filmName : nil, differs.paper ? paperName : nil, differs.ev ? ev : nil].compactMap { $0 }
        var secondary = [differs.film ? nil : filmName, differs.paper ? nil : paperName, differs.ev ? nil : ev].compactMap { $0 }
        if primary.isEmpty { primary = [filmName]; secondary.removeAll { $0 == filmName } }
        return (primary.joined(separator: " · "), secondary.joined(separator: " · "))
    }

    /// What a 120 px thumbnail can show: colour, not grain, glow, halation, diffusion or strength. A redraw of every
    /// stock costs about 2.3 s of engine time, so the thumbnail key leaves those out too (Thumbnails.swift).
    var thumbnailRuled: Look {
        var look = self
        look.grainActive = false
        look.formatLongEdgeMM = Look.defaultFormatLongEdgeMM
        look.strength = nil
        look.character = character?.thumbnailVisible
        return look
    }

    /// Film formats by long edge in mm. 645 and 6×6 share a long edge in the engine.
    static let formats: [(label: String, longEdgeMM: Double)] = [("135", 36), ("645 / 6×6", 56), ("6×7", 70)]

    /// The next (or previous) paper this film prints on, wrapping, at its default development. Slides have none.
    func steppingPaper(by offset: Int, in catalog: Catalog) -> Look {
        guard let paper, let film = catalog.stock(film) else { return self }
        let papers = catalog.papers(for: film).map(\.id)
        guard let current = papers.firstIndex(of: paper), !papers.isEmpty else { return self }
        var look = self
        look.paper = papers[((current + offset) % papers.count + papers.count) % papers.count]
        look.printDevelopmentMinutes = nil
        return look
    }

    /// The look as the helper renders it: strength is Grain Bridge's blend on top.
    var withoutStrength: Look {
        var look = self
        look.strength = nil
        return look
    }

    /// The same render without grain, for strength's grain-keeping blend (Strength.swift, Apply.swift).
    var withoutGrain: Look {
        var look = self
        look.grainActive = false
        return look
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
