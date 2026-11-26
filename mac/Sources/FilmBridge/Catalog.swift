import Foundation

/// One film or paper from the helper's catalog.
struct Stock: Equatable, Identifiable {
    let id: String
    let name: String
    let isPaper: Bool
    let isSlide: Bool
    let isCinePrint: Bool
    let targetPrint: String?
}

/// What the helper offers: its complete default params and the stocks we show.
struct Catalog {
    let defaults: JSONValue
    let stocks: [Stock]

    /// Keeps upstream spektrafilm's colour stocks only. Negs adds B&W, Fotufilm and its own
    /// stocks; these flags leave exactly upstream 28bf883's 28 colour profiles (Phase 0).
    init(_ json: JSONValue) {
        defaults = json["defaults"]
        stocks = json["profiles"].array
            .filter { !$0["bw"].bool && !$0["fotufilm"].bool && !$0["negs_built"].bool }
            .map { profile in
                Stock(id: profile["id"].string, name: profile["name"].string,
                      isPaper: profile["paper"].bool, isSlide: profile["positive"].bool,
                      isCinePrint: profile["cine_print"].bool,
                      targetPrint: profile["target_print"] == .null ? nil : profile["target_print"].string)
            }
    }

    var films: [Stock] { stocks.filter { !$0.isPaper } }
    var papers: [Stock] { stocks.filter(\.isPaper) }

    func stock(_ id: String) -> Stock? { stocks.first { $0.id == id } }
}
