import Foundation

/// The app was called Film Bridge until 2026-11-28, then Spektra Bridge for a day. Moves what either kept to
/// Grain Bridge's places, once, without overwriting anything already there.
enum EarlierNamesMigration {
    /// Application Support folder name and bundle id (settings domain) of each earlier name, oldest first.
    static let earlier = [("Film Bridge", "studio.doubletree.filmbridge"), ("Spektra Bridge", "studio.doubletree.spektrabridge")]

    /// Runs only for the real app (the standard defaults), never in tests.
    static func run(defaults: UserDefaults) {
        guard defaults === UserDefaults.standard else { return }
        let fm = FileManager.default
        let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let new = support.appendingPathComponent("Grain Bridge")
        for (name, bundleID) in earlier.reversed() {  // the newest earlier name wins
            // Render records and presets.
            let old = support.appendingPathComponent(name)
            if fm.fileExists(atPath: old.path) && !fm.fileExists(atPath: new.path) { try? fm.moveItem(at: old, to: new) }
            // Saved look, default source, pinned looks: settings lived under the old bundle id.
            if let previous = UserDefaults(suiteName: bundleID)?.persistentDomain(forName: bundleID) {
                for (key, value) in previous where defaults.object(forKey: key) == nil { defaults.set(value, forKey: key) }
            }
            // Capture One Scripts menu entries that open the old URL schemes, which nothing handles now. Ours, so removed.
            for entry in ["Open in \(name).scpt", "Open raw in \(name).scpt", "Open Capture One edit in \(name).scpt", "\(name) presets"] {
                try? fm.removeItem(at: PresetStore.captureOneScripts.appendingPathComponent(entry))
            }
        }
    }
}
