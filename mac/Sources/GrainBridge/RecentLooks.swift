// Recent looks (IMPLEMENTATION Step 28): the last looks applied, newest first, kept across launches.
import SwiftUI

struct RecentLooks {
    static let limit = 8
    private static let key = "recentLooks"
    private let defaults: UserDefaults
    private(set) var looks: [Look]

    init(defaults: UserDefaults) {
        self.defaults = defaults
        looks = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([Look].self, from: $0) } ?? []
    }

    mutating func add(_ look: Look) {
        looks.removeAll { $0 == look }
        looks.insert(look, at: 0)
        looks = Array(looks.prefix(Self.limit))
        if let data = try? JSONEncoder().encode(looks) { defaults.set(data, forKey: Self.key) }
    }

    /// The looks this engine can render; one whose stock is gone (say after an engine update) is left out.
    func valid(in catalog: Catalog) -> [Look] { looks.filter { (try? $0.validated(in: catalog)) != nil } }
}

extension BridgeModel {
    /// Sets a recent look like a preset: the image keeps its own exposure measurement.
    func applyRecentLook(_ recent: Look) {
        guard let catalog, let valid = try? recent.validated(in: catalog) else { return }
        look = valid
    }
}

/// "Recent" under Your presets in the stock list.
struct RecentLooksSection: View {
    @Bindable var model: BridgeModel

    var body: some View {
        if let catalog = model.catalog {
            let looks = model.recentLooks.valid(in: catalog)
            if !looks.isEmpty {
                Section("Recent") {
                    ForEach(looks, id: \.self) { recent in
                        Button { model.applyRecentLook(recent) } label: { LookRow(model: model, look: recent, title: recent.title(in: catalog)) }
                            .buttonStyle(.plain)
                            .help("Use this look again. The image keeps its own exposure measurement.")
                    }
                }
            }
        }
    }
}

/// A preset or recent look in the stock list, with its thumbnail on the open photo when there is one.
struct LookRow: View {
    let model: BridgeModel
    let look: Look
    let title: String

    var body: some View {
        HStack(spacing: 8) {
            ThumbnailCell(image: model.lookThumbnails[look.thumbnailRuled])
            Text(title).lineLimit(1)
        }
    }
}

/// A list row's small thumbnail, grey until it renders. Used by the stock list and the look lists.
struct ThumbnailCell: View {
    let image: CGImage?

    var body: some View {
        SwiftUI.Group {
            if let image {
                Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fill)
            } else {
                Color.secondary.opacity(0.15)
            }
        }
        .frame(width: 48, height: 32)
        .clipShape(RoundedRectangle(cornerRadius: 3))
    }
}
