// Which editors are on this Mac, so a Lightroom-only user never sees Capture One instructions or controls, and the
// Lightroom Classic Edit In preset (the installer writes it too; this covers a Lightroom installed later or a moved app).
import Foundation

enum Hosts {
    /// Read once at launch: installing an editor while Grain Bridge runs shows up on its next launch.
    static let hasCaptureOne = CaptureOne.isRunning
        || ((try? FileManager.default.contentsOfDirectory(atPath: "/Applications")) ?? [])
            .contains { $0.hasPrefix("Capture One") && $0.hasSuffix(".app") }

    /// Lightroom Classic makes this folder on its first run (the installer's test too).
    static var lightroomFolder: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Adobe/Lightroom", isDirectory: true)
    }

    static let hasLightroomClassic = FileManager.default.fileExists(atPath: lightroomFolder.path)

    /// What the empty window says, for the editors this Mac has.
    static func emptyStateText(captureOne: Bool, lightroom: Bool) -> String {
        var lines: [String] = []
        if captureOne {
            lines.append("In Capture One, select an image, then choose Open selected image, or use Image > Edit With > Grain Bridge.")
        }
        if lightroom { lines.append("In Lightroom Classic, choose Photo > Edit In > Grain Bridge.") }
        return lines.isEmpty ? "Grain Bridge works with Capture One Pro and Lightroom Classic." : lines.joined(separator: "\n\n")
    }
}

enum LightroomPreset {
    /// The id in installer/Grain Bridge.lrtemplate: how our preset is told apart from the user's own.
    static let id = "6B1F9D2E-3C47-4E8A-9B15-0D2C7A4E5F61"

    /// Adds Grain Bridge under Edit In when Lightroom Classic has run and our preset is missing, or points our preset
    /// at `appPath` when the app it names is gone. Never touches another preset, or ours while its app exists.
    static func install(lightroom: URL, template: URL?, appPath: String) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: lightroom.path) else { return }
        let presets = lightroom.appendingPathComponent("External Editor Presets", isDirectory: true)
        let existing = (try? fm.contentsOfDirectory(at: presets, includingPropertiesForKeys: nil)) ?? []
        if let ours = existing.first(where: { $0.pathExtension == "lrtemplate" && (text(of: $0)?.contains(id) ?? false) }) {
            guard let text = text(of: ours), let current = editorPath(in: text), !fm.fileExists(atPath: current) else { return }
            try? text.replacingOccurrences(of: "\"\(current)\"", with: "\"\(appPath)\"").write(to: ours, atomically: true, encoding: .utf8)
            return
        }
        let target = presets.appendingPathComponent("Grain Bridge.lrtemplate")
        // A file of the user's own under our name stays theirs.
        guard !fm.fileExists(atPath: target.path), let template, let text = text(of: template) else { return }
        try? fm.createDirectory(at: presets, withIntermediateDirectories: true)
        try? text.replacingOccurrences(of: "@APP@", with: appPath).write(to: target, atomically: true, encoding: .utf8)
    }

    /// The app a preset opens: its `externalEditorFullPath` value.
    static func editorPath(in text: String) -> String? {
        guard let match = text.firstMatch(of: #/externalEditorFullPath = "([^"]*)"/#) else { return nil }
        return String(match.1)
    }

    private static func text(of url: URL) -> String? { try? String(contentsOf: url, encoding: .utf8) }
}
