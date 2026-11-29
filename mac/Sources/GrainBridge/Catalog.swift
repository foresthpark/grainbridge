import Foundation

/// Who made a profile. Only upstream's can be checked against upstream spektrafilm (reference/accuracy).
enum StockSource: String {
    case upstream = "Upstream"
    case negs = "Negs"
    case fotufilm = "Fotufilm"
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

    /// Whether the user can choose how long it develops.
    var hasDevelopmentChoice: Bool { developmentTimes.count > 1 }
}

/// What the helper offers: its complete default params and every stock it ships
/// (upstream's, Negs' own and Fotufilm's, colour and B&W; Forest's call, 2026-11-28).
struct Catalog {
    let defaults: JSONValue
    let stocks: [Stock]

    init(_ json: JSONValue) {
        defaults = json["defaults"]
        stocks = json["profiles"].array.map { profile in
            let source: StockSource = profile["negs_built"].bool ? .negs : profile["fotufilm"].bool ? .fotufilm : .upstream
            return Stock(id: profile["id"].string, name: profile["name"].string,
                         isPaper: profile["paper"].bool, isSlide: profile["positive"].bool,
                         isCinePrint: profile["cine_print"].bool, isBW: profile["bw"].bool, source: source,
                         targetPrint: profile["target_print"] == .null ? nil : profile["target_print"].string,
                         developmentTimes: profile["development_times"].array.map(\.double))
        }
    }

    var films: [Stock] { stocks.filter { !$0.isPaper } }
    var papers: [Stock] { stocks.filter(\.isPaper) }

    func stock(_ id: String) -> Stock? { stocks.first { $0.id == id } }

    /// Papers a film can print on: B&W papers for B&W films, colour papers for colour films.
    func papers(for film: Stock) -> [Stock] { papers.filter { $0.isBW == film.isBW } }

    /// The paper a film starts on: none for slides, else its target print. A negative without one
    /// (Kodak Double-X) gets a paper of its kind, a cine print first.
    func defaultPaper(for film: Stock) -> String? {
        if film.isSlide { return nil }
        if let target = film.targetPrint { return target }
        let candidates = papers(for: film)
        return (candidates.first(where: \.isCinePrint) ?? candidates.first)?.id
    }
}
