import Foundation

/// Who made a profile. Only upstream's can be checked against upstream spektrafilm (reference/accuracy).
enum StockSource: String {
    case upstream = "Upstream"
    case negs = "Negs"
    case fotufilm = "Fotufilm"
    /// Built by Grain Bridge from a manufacturer's datasheet (`stocks/`, CLAUDE.md non-negotiable 1).
    case grainBridge = "Grain Bridge"
}

/// One film or paper from the helper's catalog.
struct Stock: Equatable, Identifiable {
    let id: String
    let name: String
    let isPaper: Bool
    let isSlide: Bool
    let isCinePrint: Bool
    let isBW: Bool
    let source: StockSource
    let targetPrint: String?
    /// Minutes the stock was measured at developing (B&W only; empty for colour).
    var developmentTimes: [Double] = []
    /// Per-channel RMS granularity from the datasheet; nil for papers and profiles without one.
    var rmsGranularity: [Double]? = nil
    /// Stops each camera filter costs on this film (B&W films only), keyed by the filter's catalog key.
    var colorFilterStops: [String: Double] = [:]
    /// The profile was built from the manufacturer's datasheet.
    var hasManufacturerData = false
    /// Grain fields every render sends: the helper's grain presets are compiled in, so it has none for our own stocks.
    var grainOverrides: [String: JSONValue] = [:]

    /// Whether the user can choose how long it develops.
    var hasDevelopmentChoice: Bool { developmentTimes.count > 1 }
}

/// A B&W contrast filter from the helper's catalog.
struct CameraFilter: Equatable, Identifiable {
    let id: String
    let name: String
    let glass: String
    let colourHex: String
}

/// What the helper offers: its complete default params and every stock it ships
/// (upstream's, Negs' own and Fotufilm's, colour and B&W; Forest's call, 2026-11-28).
struct Catalog {
    let defaults: JSONValue
    let stocks: [Stock]
    let colorFilters: [CameraFilter]

    /// `ownStocks`: Grain Bridge's own recipes by stock id (`ownStocks(in:)`); their grain replaces the helper's schema default.
    init(_ json: JSONValue, ownStocks: [String: JSONValue] = [:]) {
        defaults = json["defaults"]
        stocks = json["profiles"].array.map { profile in
            let recipe = ownStocks[profile["id"].string]
            let source: StockSource = recipe != nil ? .grainBridge
                : profile["negs_built"].bool ? .negs : profile["fotufilm"].bool ? .fotufilm : .upstream
            var stock = Stock(id: profile["id"].string, name: profile["name"].string,
                         isPaper: profile["paper"].bool, isSlide: profile["positive"].bool,
                         isCinePrint: profile["cine_print"].bool, isBW: profile["bw"].bool, source: source,
                         targetPrint: profile["target_print"] == .null ? nil : profile["target_print"].string,
                         developmentTimes: profile["development_times"].array.map(\.double),
                         rmsGranularity: profile["grain"]["rms_granularity"] == .null ? nil
                             : profile["grain"]["rms_granularity"].array.map(\.double),
                         colorFilterStops: profile["color_filter_stops"].object.mapValues(\.double),
                         hasManufacturerData: profile["manufacturer_data"].bool)
            if let recipe {
                stock.grainOverrides = Self.grainFields(recipe["grain"])
                stock.rmsGranularity = stock.grainOverrides["film_render.grain.rms_granularity"]?.array.map(\.double)
            }
            return stock
        }
        colorFilters = json["color_filters"].array.map {
            CameraFilter(id: $0["key"].string, name: $0["name"].string, glass: $0["glass"].string, colourHex: $0["colour"].string)
        }
    }

    /// Where the app's own stocks are: the bundle's `stocks` folder, or `GRAINBRIDGE_STOCKS` for dev runs.
    static var bundledStocksFolder: URL {
        ProcessInfo.processInfo.environment["GRAINBRIDGE_STOCKS"].map(URL.init(fileURLWithPath:))
            ?? Bundle.main.resourceURL!.appendingPathComponent("stocks")
    }

    /// Each `<stock>/recipe.json` in `folder`, by the film id it builds. None when the folder is missing.
    static func ownStocks(in folder: URL) -> [String: JSONValue] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        var recipes: [String: JSONValue] = [:]
        for name in names {
            guard let data = try? Data(contentsOf: folder.appendingPathComponent("\(name)/recipe.json")),
                  let recipe = try? JSONDecoder().decode(JSONValue.self, from: data) else { continue }
            recipes[recipe["film.id"].string] = recipe
        }
        return recipes
    }

    /// The recipe's grain as render fields. A one-value B&W figure fills the helper's three lanes.
    private static func grainFields(_ grain: JSONValue) -> [String: JSONValue] {
        var fields: [String: JSONValue] = [:]
        for key in ["rms_granularity", "uniformity", "density_min"] {
            let values = grain[key].array
            guard !values.isEmpty else { continue }
            fields["film_render.grain.\(key)"] = .array(values.count == 1 ? Array(repeating: values[0], count: 3) : values)
        }
        if case .array = grain["particle_scale_sublayers"] {
            fields["film_render.grain.particle_scale_sublayers"] = grain["particle_scale_sublayers"]
        }
        return fields
    }

    var films: [Stock] { stocks.filter { !$0.isPaper } }
    var papers: [Stock] { stocks.filter(\.isPaper) }

    func stock(_ id: String) -> Stock? { stocks.first { $0.id == id } }

    /// Papers a film can print on: B&W papers for B&W films, colour papers for colour films.
    func papers(for film: Stock) -> [Stock] { papers.filter { $0.isBW == film.isBW } }

    /// Papers for "Compare papers": the film's target print first, then the rest of its kind in catalog order, cine
    /// prints last unless the film prints on one. At most one compare grid's worth; none for slides.
    func comparePapers(for film: Stock, limit: Int = 4) -> [String] {
        guard let first = defaultPaper(for: film) else { return [] }
        let printsOnCine = stock(first)?.isCinePrint == true
        let others = papers(for: film).filter { $0.id != first }
        let ordered = others.filter { $0.isCinePrint == printsOnCine } + others.filter { $0.isCinePrint != printsOnCine }
        return Array(([first] + ordered.map(\.id)).prefix(limit))
    }

    /// The paper a film starts on: none for slides, else its target print. A negative without one
    /// (Kodak Double-X) gets a paper of its kind, a cine print first.
    func defaultPaper(for film: Stock) -> String? {
        if film.isSlide { return nil }
        if let target = film.targetPrint { return target }
        let candidates = papers(for: film)
        return (candidates.first(where: \.isCinePrint) ?? candidates.first)?.id
    }
}
