// Favourite stocks (IMPLEMENTATION Step 28): starred films shown first in the stock list, kept across launches.
import Foundation

struct Favourites {
    private static let key = "favouriteStocks"
    private let defaults: UserDefaults
    /// Film ids in the order they were starred.
    private(set) var ids: [String]

    init(defaults: UserDefaults) {
        self.defaults = defaults
        ids = defaults.stringArray(forKey: Self.key) ?? []
    }

    func contains(_ id: String) -> Bool { ids.contains(id) }

    mutating func toggle(_ id: String) {
        if let index = ids.firstIndex(of: id) { ids.remove(at: index) } else { ids.append(id) }
        defaults.set(ids, forKey: Self.key)
    }

    /// The starred films this engine ships; others (say after an engine update) are skipped.
    func stocks(in catalog: Catalog) -> [Stock] { ids.compactMap(catalog.stock) }
}
