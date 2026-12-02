// Port of app/src/StockList.tsx. The originals are in commit ebfb0c9.
import SwiftUI

struct StockList: View {
    @Bindable var model: BridgeModel
    @State private var query = ""

    struct Group: Identifiable {
        let name: String
        let films: [Stock]
        var id: String { name }
    }

    /// From the profiles' metadata: B&W first, then slides are positive, cinema films print on a cine print stock.
    static func groups(_ catalog: Catalog, query: String) -> [Group] {
        let matching = catalog.films.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
        func category(_ film: Stock) -> String {
            if film.isBW { return "Black and white" }
            if film.isSlide { return "Slide" }
            if let print = film.targetPrint, catalog.stock(print)?.isCinePrint == true { return "Cinema" }
            return "Negative"
        }
        return ["Negative", "Slide", "Cinema", "Black and white"]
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
                    if query.isEmpty {
                        PresetSection(model: model)
                        RecentLooksSection(model: model)
                    }
                    let favourites = model.favourites.stocks(in: catalog)
                    if query.isEmpty, !favourites.isEmpty {
                        Section("Favourites") {
                            ForEach(favourites) { film in row(film).tag(film.id) }
                        }
                    }
                    ForEach(Self.groups(catalog, query: query)) { group in
                        Section(group.name) {
                            ForEach(group.films) { film in row(film).tag(film.id) }
                        }
                    }
                }
            } else {
                Spacer()
            }
        }
    }

    private func row(_ film: Stock) -> some View {
        HStack(spacing: 8) {
            SwiftUI.Group {
                if let thumbnail = model.blendedThumbnails[film.id] ?? model.thumbnails[film.id] {
                    Image(decorative: thumbnail, scale: 1).resizable().aspectRatio(contentMode: .fill)
                } else {
                    Color.secondary.opacity(0.15)
                }
            }
            .frame(width: 48, height: 32)
            .clipShape(RoundedRectangle(cornerRadius: 3))
            Text(film.name)
            if model.favourites.contains(film.id) {
                Image(systemName: "star.fill").font(.caption2).foregroundStyle(.secondary)
                    .accessibilityLabel("Favourite")
            }
            if film.source != .upstream {
                Spacer()
                // Not from upstream spektrafilm, so not checked against it (reference/accuracy).
                Text(film.source.rawValue).font(.caption2).foregroundStyle(.secondary)
            }
        }
        .contextMenu {
            Button(model.favourites.contains(film.id) ? "Remove from favourites" : "Add to favourites") {
                model.favourites.toggle(film.id)
            }
        }
    }

    /// Picking a film also picks its default paper; slides have no paper.
    private func selectedFilm(_ catalog: Catalog) -> Binding<String?> {
        Binding(
            get: { model.look.film },
            set: { id in
                guard let id, let film = catalog.stock(id) else { return }
                // Development times belong to one stock, so a new film starts at its defaults. One assignment, one render.
                var look = model.look.atDefaultDevelopment
                look.film = id
                look.paper = catalog.defaultPaper(for: film)
                model.look = look
            }
        )
    }
}
