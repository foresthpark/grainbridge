// "About this film" (IMPLEMENTATION Step 28): what the helper's catalog says about a film, in plain words.
// Only catalog facts: never hard-coded descriptions (CLAUDE.md non-negotiable 4).
import SwiftUI

enum StockInfo {
    static func lines(for stock: Stock, in catalog: Catalog) -> [(label: String, value: String)] {
        var lines: [(label: String, value: String)] = [("Type", type(of: stock, in: catalog))]
        lines.append(("Profile from", stock.source == .upstream ? "spektrafilm" : stock.source.rawValue))
        if stock.hasManufacturerData { lines.append(("Data", "Built from the manufacturer's datasheet")) }
        if !stock.isSlide, let print = stock.targetPrint.flatMap(catalog.stock) { lines.append(("Prints on", print.name)) }
        if stock.hasDevelopmentChoice {
            let times = stock.developmentTimes.map { $0.formatted() }
            lines.append(("Development", times.dropLast().joined(separator: ", ") + " or " + times.last! + " min"))
        }
        if let rms = stock.rmsGranularity, let first = rms.first {
            let value = rms.allSatisfy { $0 == first } ? first.formatted()
                : zip(["R", "G", "B"], rms).map { "\($0) \($1.formatted())" }.joined(separator: ", ")
            lines.append(("Grain", "RMS granularity \(value) (lower is finer)"))
        }
        let factors = catalog.colorFilters.compactMap { filter in
            stock.colorFilterStops[filter.id].map { "\(filter.name) \($0.formatted())" }
        }
        if !factors.isEmpty { lines.append(("Filter factors", factors.joined(separator: ", ") + " stops")) }
        return lines
    }

    private static func type(of stock: Stock, in catalog: Catalog) -> String {
        if stock.isBW { return stock.isSlide ? "Black and white slide" : "Black and white negative" }
        if stock.isSlide { return "Slide" }
        let printsOnCine = stock.targetPrint.flatMap(catalog.stock)?.isCinePrint == true
        return printsOnCine ? "Cinema negative" : "Colour negative"
    }
}

/// The section in the right column, collapsed by default; ⌘I opens and closes it.
struct FilmInfoSection: View {
    @Bindable var model: BridgeModel

    var body: some View {
        if let catalog = model.catalog, let film = catalog.stock(model.look.film) {
            Section {
                DisclosureGroup("About this film", isExpanded: $model.isShowingFilmInfo) {
                    ForEach(StockInfo.lines(for: film, in: catalog), id: \.label) { line in
                        LabeledContent(line.label) { Text(line.value).multilineTextAlignment(.trailing) }
                    }
                }
            }
        }
    }
}
