// Presets (IMPLEMENTATION Step 17): a named look, one JSON file each in Application Support.
import Foundation

/// A named look. It names stocks by id only and never carries profile data (HANDOFF §1, §10).
/// The image's own locked EV and crop fraction are not part of it, so it applies to any image.
struct Preset: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    var look: Look
    var created = Date()
    var engine = RenderRecords.currentEngine
}

struct PresetStore {
    static var defaultFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Grain Bridge/presets", isDirectory: true)
    }

    static let fileExtension = "json"

    /// Capture One's Scripts menu folder. Preset scripts go in a subfolder of it, but only once Grain Bridge's
    /// Open entries are there (`installOpenEntries`, or `just install-c1-script` for a dev build).
    static var captureOneScripts: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Scripts/Capture One Scripts", isDirectory: true)
    }

    let folder: URL
    /// nil leaves Capture One's Scripts menu alone (tests).
    var scripts: URL?

    /// Puts the app's compiled Open entries (Contents/Resources/capture-one) in Capture One's Scripts menu,
    /// replacing an entry that differs, so an installed or updated app needs no setup step. No-op without them (tests).
    func installOpenEntries(from bundled: URL?) {
        guard let scripts, let bundled,
              let entries = try? FileManager.default.contentsOfDirectory(at: bundled, includingPropertiesForKeys: nil)
        else { return }
        try? FileManager.default.createDirectory(at: scripts, withIntermediateDirectories: true)
        for entry in entries where entry.pathExtension == "scpt" {
            let installed = scripts.appendingPathComponent(entry.lastPathComponent)
            guard !FileManager.default.contentsEqual(atPath: entry.path, andPath: installed.path) else { continue }
            try? FileManager.default.removeItem(at: installed)
            try? FileManager.default.copyItem(at: entry, to: installed)
        }
    }

    /// Rewrites "Grain Bridge presets" in Capture One's Scripts menu: one entry per usable preset,
    /// each opening grainbridge://apply?preset=<id>. Removed presets lose their entry.
    func syncScripts(_ presets: [Preset]) {
        guard let scripts, FileManager.default.fileExists(atPath: scripts.appendingPathComponent("Open raw in Grain Bridge.scpt").path)
        else { return }
        let menu = scripts.appendingPathComponent("Grain Bridge presets", isDirectory: true)
        try? FileManager.default.removeItem(at: menu)
        try? FileManager.default.createDirectory(at: menu, withIntermediateDirectories: true)
        for preset in presets {
            let name = preset.name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            let compile = Process()
            compile.executableURL = URL(fileURLWithPath: "/usr/bin/osacompile")
            compile.arguments = ["-o", menu.appendingPathComponent("\(name).scpt").path,
                                 "-e", "open location \"grainbridge://apply?preset=\(preset.id.uuidString)\""]
            try? compile.run()
            compile.waitUntilExit()
        }
    }

    /// Every preset that decodes, by name. A file that does not decode is skipped.
    func all() -> [Preset] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == Self.fileExtension }
            .compactMap { try? Self.read($0) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func save(_ preset: Preset) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Self.write(preset, to: file(for: preset))
    }

    func delete(_ preset: Preset) {
        try? FileManager.default.removeItem(at: file(for: preset))
    }

    /// Adds a preset file from elsewhere as a new preset, so it never replaces one already here.
    func importFile(_ url: URL) throws -> Preset {
        var preset = try Self.read(url)
        preset.id = UUID()
        try save(preset)
        return preset
    }

    static func write(_ preset: Preset, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(preset).write(to: url, options: .atomic)
    }

    static func read(_ url: URL) throws -> Preset {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do { return try decoder.decode(Preset.self, from: Data(contentsOf: url)) }
        catch { throw EngineError(message: "\(url.lastPathComponent) is not a Grain Bridge preset") }
    }

    private func file(for preset: Preset) -> URL {
        folder.appendingPathComponent("\(preset.id.uuidString).\(Self.fileExtension)")
    }
}

extension BridgeModel {
    /// Why a preset cannot be used with this engine, or nil when it can.
    func presetProblem(_ preset: Preset) -> String? {
        guard let catalog else { return "The engine is not running" }
        do { _ = try preset.look.validated(in: catalog); return nil }
        catch { return "\((error as? EngineError)?.message ?? error.localizedDescription). This engine does not have it." }
    }

    /// Sets the look and leaves the image's locked EV and crop fraction alone.
    func applyPreset(_ preset: Preset) {
        guard presetProblem(preset) == nil else { return }
        look = preset.look
    }

    func saveCurrentLookAsPreset(named name: String) {
        updatePresets { try $0.save(Preset(name: name, look: look)) }
    }

    func renamePreset(_ preset: Preset, to name: String) {
        var renamed = preset
        renamed.name = name
        updatePresets { try $0.save(renamed) }
    }

    func duplicatePreset(_ preset: Preset) {
        updatePresets { try $0.save(Preset(name: "\(preset.name) copy", look: preset.look)) }
    }

    func deletePreset(_ preset: Preset) {
        updatePresets { $0.delete(preset) }
    }

    func importPreset(from url: URL) {
        updatePresets { _ = try $0.importFile(url) }
    }

    func exportPreset(_ preset: Preset, to url: URL) {
        do { try PresetStore.write(preset, to: url) } catch { errorMessage = error.localizedDescription }
    }

    func reloadPresets() {
        presets = presetStore.all()
        let store = presetStore, usable = presets.filter { presetProblem($0) == nil }
        Task.detached { store.syncScripts(usable) }
        Task { await renderLookThumbnails() }
    }

    /// Quick apply: the preset on every selected image, without touching the window's look afterwards.
    func quickApply(_ preset: Preset) async {
        await start()
        guard presetProblem(preset) == nil else { errorMessage = presetProblem(preset); return }
        let previous = look
        await runBatch(look: preset.look, policy: .perImage)
        look = previous
        // Quick apply is not a look change in this window: the last photo's history starts from the look put back.
        if image != nil { history = LookHistory(start: previous) }
    }

    /// grainbridge://apply?preset=<id>, from a preset's entry in Capture One's Scripts menu.
    func quickApply(url: URL) async {
        await start()
        let id = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "preset" }?.value
        guard let preset = presets.first(where: { $0.id.uuidString == id }) else {
            errorMessage = "That preset no longer exists. Its Capture One menu entry is removed the next time Grain Bridge starts."
            return
        }
        await quickApply(preset)
    }

    private func updatePresets(_ change: (PresetStore) throws -> Void) {
        do { try change(presetStore) } catch { errorMessage = error.localizedDescription }
        reloadPresets()
    }
}
