// Port of app/src/StockList.tsx.
import SwiftUI

struct StockList: View {
    @Bindable var model: BridgeModel
    @State private var query = ""

    struct Group: Identifiable {
        let name: String
        let films: [Stock]
        var id: String { name }
    }

    /// From upstream metadata: slides are positive, cinema films print on a cine print stock.
    static func groups(_ catalog: Catalog, query: String) -> [Group] {
        let matching = catalog.films.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
        func category(_ film: Stock) -> String {
            if film.isSlide { return "Slide" }
            if let print = film.targetPrint, catalog.stock(print)?.isCinePrint == true { return "Cinema" }
            return "Negative"
        }
        return ["Negative", "Slide", "Cinema"]
            .map { name in Group(name: name, films: matching.filter { category($0) == name }) }
            .filter { !$0.films.isEmpty }
    }

    var body: some View {
        VStack(spacing: 0) {
            TextField("Search film stocks", text: $query)
                .textFieldStyle(.roundedBorder)
                .padding(8)
            if let catalog = model.catalog {
                List(selection: selectedFilm(catalog)) {
                    ForEach(Self.groups(catalog, query: query)) { group in
                        Section(group.name) {
                            ForEach(group.films) { Text($0.name).tag($0.id) }
                        }
                    }
                }
            } else {
                Spacer()
            }
        }
    }

    /// Picking a film also picks its target print; slides have no paper.
    private func selectedFilm(_ catalog: Catalog) -> Binding<String?> {
        Binding(
            get: { model.look.film },
            set: { id in
                guard let id, let film = catalog.stock(id) else { return }
                model.look.film = id
                model.look.paper = film.isSlide ? nil : film.targetPrint
            }
        )
    }
}
