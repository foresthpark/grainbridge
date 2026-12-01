// Step 15, without new dependencies: how each applied result was made, so opening it again restores the look.
import Foundation

/// Everything needed to make a result again (HANDOFF settings schema).
struct RenderRecord: Codable, Equatable {
    let output: String
    let source: String
    let sourceVariant: String
    let look: Look
    let lockedEV: Double
    let cropFraction: Double
    /// The engine build that rendered it; a different one may give a slightly different result.
    let engine: String
    let created: Date
    /// Raw or Capture One edit, and the raw's matched white balance. Nil in records made before 2026-11-28.
    var developedFrom: ImageSource? = nil
    var whiteBalance: WhiteBalance? = nil
    /// Written into a handed TIFF's XMP (`HandedMetadata.renderTag`), so a re-edit finds this record even after the
    /// host renames or rewrites the file. Nil for Capture One placements and records made before 2026-12-01.
    var id: UUID? = nil
    /// A handed TIFF's pixels as the host handed them over, before any film: re-edits render from it, never film on film.
    var preFilm: String? = nil
    /// The handed TIFF as Grain Bridge wrote it. Another revision means something changed it since.
    var handedRevision: HandedTIFF.Revision? = nil
}

/// A JSON list in Application Support. Results are found by the path Capture One reports for them.
/// ponytail: one file read and rewritten whole; move to SQLite if it grows past a few thousand renders.
struct RenderRecords {
    static var defaultFile: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Grain Bridge/renders.json")
    }

    /// The pinned Negs commit, written into Info.plist by make_app.sh. "dev" under swift test.
    static var currentEngine: String {
        Bundle.main.object(forInfoDictionaryKey: "GrainBridgeEngine") as? String ?? "dev"
    }

    let file: URL

    func all() -> [RenderRecord] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([RenderRecord].self, from: data)) ?? []
    }

    func add(_ record: RenderRecord) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(all() + [record]).write(to: file, options: .atomic)
    }

    /// Pre-film copies of handed TIFFs, beside the records that point to them.
    var preFilmFolder: URL { file.deletingLastPathComponent().appendingPathComponent("pre-film", isDirectory: true) }

    func record(id: UUID) -> RenderRecord? {
        all().last { $0.id == id }
    }

    /// Deletes pre-film copies that no result on disk needs any more (the host's file was deleted or renamed).
    /// ponytail: reads every record and checks every output once a launch; fine into the thousands.
    func prunePreFilm() {
        let fm = FileManager.default
        guard let copies = try? fm.contentsOfDirectory(at: preFilmFolder, includingPropertiesForKeys: nil) else { return }
        let needed = Set(all().filter { fm.fileExists(atPath: $0.output) }.compactMap { $0.preFilm.map { URL(fileURLWithPath: $0).lastPathComponent } })
        for copy in copies where !needed.contains(copy.lastPathComponent) { try? fm.removeItem(at: copy) }
    }

    /// The newest record for a result at `path`.
    func record(forOutput path: URL) -> RenderRecord? {
        all().last { URL(fileURLWithPath: $0.output).standardizedFileURL == path.standardizedFileURL }
    }
}
