// A TIFF handed over by a host's external-editor command (Forest, 2026-11-30): Capture One's Edit With or
// Lightroom Classic's Edit In. The host renders the photo with its edits into a new TIFF and opens it here. Grain
// Bridge develops the film from those pixels and Apply writes the result into that TIFF, which the host picks
// up without a reimport (Capture One: c1-spike-catalog, 2026-11-28; Lightroom Classic: checked 2026-11-30).
// This is CLAUDE.md non-negotiable 6's one exception to never overwriting.
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A hidden name of our own beside `target`, for writing a file before it is moved into place: the host never
/// sees half a file, and a file someone else left beside the target is never touched.
func stagingFile(beside target: URL) -> URL {
    target.deletingLastPathComponent().appendingPathComponent(".\(target.lastPathComponent).\(UUID().uuidString).partial")
}

extension Selection {
    /// A handed TIFF in the shape the rest of the app reads: its path, name and a whole-frame crop.
    /// ponytail: it has no Capture One document, so `isSession` and `documentName` mean nothing here; Apply and
    /// Diagnostics branch on `OpenImage.handedTIFF` before reading them. An origin enum if a third source appears.
    static func handed(_ file: URL) -> Selection {
        Selection(documentName: "", isSession: false, capturesFolder: nil, imagePath: file,
                  variantName: file.deletingPathExtension().lastPathComponent, cropFraction: 1)
    }
}

/// The TIFF a host handed over, as it was when it opened.
struct HandedTIFF: Equatable {
    /// The host's file: Apply writes into it. Never read again after opening; the snapshot is.
    let target: URL
    /// Apply may write only into a TIFF the host has just made for this hand-over. Anything older might be
    /// someone's master, so it opens for viewing only.
    var isWritable: Bool
    /// The helper's name for the TIFF's colour space, also the space Apply saves in, so the host gets back what it sent.
    let colorSpace: String
    let bitDepth: Int
    /// Size and modification date at open. A different revision at Apply means the host changed the file since.
    var revision: Revision
    /// The photo as the host first handed it over, kept by the first Apply (RenderRecords.preFilmFolder). Set on a
    /// re-edit, where it is also what the film develops from.
    var preFilm: URL?
    /// A re-edit of a file that changed since Grain Bridge wrote it: Apply asks before replacing it.
    var changedSinceWritten = false

    struct Revision: Equatable, Codable {
        let size: Int
        let modified: Date

        /// The date as Date's own seconds (since 2001), exactly: the records' ISO 8601 dates keep whole seconds
        /// only, converting to 1970 seconds rounds, and a rewrite within the same second must still count as a change.
        private enum CodingKeys: String, CodingKey { case size, modified }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            size = try container.decode(Int.self, forKey: .size)
            modified = Date(timeIntervalSinceReferenceDate: try container.decode(Double.self, forKey: .modified))
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(size, forKey: .size)
            try container.encode(modified.timeIntervalSinceReferenceDate, forKey: .modified)
        }

        init(size: Int, modified: Date) {
            self.size = size
            self.modified = modified
        }

        /// Read fresh from disk: `URL.resourceValues` caches per URL object and would miss the host's change.
        init(of url: URL) throws {
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            size = (attributes[.size] as? NSNumber)?.intValue ?? -1
            modified = attributes[.modificationDate] as? Date ?? .distantPast
        }
    }

    /// A host creates its hand-over TIFF moments before opening it; an older file is an Open With of an existing one.
    static let freshWindow: TimeInterval = 120

    /// The helper's TIFF writer keeps offsets in 32 bits (vendor/negs rawler writer.rs, `TiffWriter.position`).
    /// A 16-bit RGB result is 6 bytes a pixel; keep well clear of 4 GiB for tables and metadata.
    static let maxOutputBytes = 3_800_000_000

    /// Whether `file` looks like a host's fresh hand-over: a TIFF made in the last two minutes.
    static func isFresh(_ file: URL, now: Date = Date()) -> Bool {
        guard ImageSource.isTIFF(file),
              let created = try? file.resourceValues(forKeys: [.creationDateKey]).creationDate
        else { return false }
        return now.timeIntervalSince(created) < freshWindow
    }

    /// Which files of one hand-over burst the host made for it. A host writes its copies one after another, so the
    /// newest counts from `arrived` and each older one from the next newer file's creation.
    static func freshInGroup(created: [Date], arrived: Date) -> [Bool] {
        var fresh = Array(repeating: false, count: created.count)
        var reference = arrived
        for index in created.indices.sorted(by: { created[$0] > created[$1] }) {
            guard reference.timeIntervalSince(created[index]) < freshWindow else { break }
            fresh[index] = true
            reference = created[index]
        }
        return fresh
    }

    /// Checks the TIFF is one the film render can read, and notes its colour space and revision. `writable` overrides
    /// the freshness test, for a burst (`freshInGroup`) or a re-edit.
    static func open(_ target: URL, now: Date = Date(), writable: Bool? = nil) throws -> HandedTIFF {
        let revision = try Revision(of: target)
        guard let source = CGImageSourceCreateWithURL(target as CFURL, nil),
              CGImageSourceGetType(source) as String? == UTType.tiff.identifier
        else { throw EngineError(message: "\(target.lastPathComponent) is not a TIFF. Set the host to hand over TIFF files.") }
        guard CGImageSourceGetCount(source) == 1,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        else { throw EngineError(message: "\(target.lastPathComponent) has more than one image. Hand over a single flattened TIFF.") }
        let depth = properties[kCGImagePropertyDepth] as? Int ?? 0
        let hasAlpha = properties[kCGImagePropertyHasAlpha] as? Bool ?? false
        guard properties[kCGImagePropertyColorModel] as? String == kCGImagePropertyColorModelRGB as String,
              !hasAlpha, depth == 8 || depth == 16
        else { throw EngineError(message: "\(target.lastPathComponent) must be RGB, 8 or 16 bits, without transparency. Set the host to TIFF, RGB, 16 bits.") }
        // ponytail: hosts bake orientation into the pixels of the copy they hand over; rotated TIFFs wait until one appears.
        guard (properties[kCGImagePropertyOrientation] as? Int ?? 1) == 1 else {
            throw EngineError(message: "\(target.lastPathComponent) is stored rotated. Hand over a copy with the host's adjustments, which is upright.")
        }
        let width = properties[kCGImagePropertyPixelWidth] as? Int ?? 0
        let height = properties[kCGImagePropertyPixelHeight] as? Int ?? 0
        let (bytes, overflow) = (6 * width).multipliedReportingOverflow(by: height)
        guard width > 0, height > 0, !overflow, bytes <= maxOutputBytes else {
            throw EngineError(message: "\(target.lastPathComponent) is too large to save as a TIFF here. Hand over a smaller copy.")
        }
        guard let space = colorSpace(profile: properties[kCGImagePropertyProfileName] as? String) else {
            throw EngineError(message: "\(target.lastPathComponent) has no ProPhoto RGB, Adobe RGB or sRGB profile. Set the host to one of these.")
        }
        // ponytail: freshness stands in for "the host made this copy for us"; a layered master is never fresh.
        return HandedTIFF(target: target, isWritable: writable ?? isFresh(target, now: now), colorSpace: space, bitDepth: depth,
                          revision: revision)
    }

    /// The helper settings that read this TIFF's pixels in its own colour space.
    var helperOverrides: [String: JSONValue] { ["io.input_color_space": .string(colorSpace)] }

    /// The helper's colour space for an embedded profile's name. Capture One's and Lightroom's ProPhoto profiles
    /// both call themselves "ProPhoto RGB"; Capture One's sRGB is "sRGB Color Space Profile".
    static func colorSpace(profile: String?) -> String? {
        guard let profile = profile?.lowercased() else { return nil }
        if profile.contains("prophoto") || profile.contains("romm") { return "ProPhoto RGB" }
        if profile.contains("adobe rgb") { return "Adobe RGB (1998)" }
        if profile.contains("srgb") { return "sRGB" }
        return nil
    }

    /// Moves a finished file (written to `stagingFile(beside: target)`) over the host's file in one rename, so the
    /// host never reads half a file. Refuses if the host changed the file since it opened, and returns the new
    /// revision for the next Apply. The caller removes `staged` if this throws.
    func commit(_ staged: URL) throws -> Revision {
        guard isWritable else {
            throw EngineError(message: "\(target.lastPathComponent) was not made for this edit, so it is not changed. To write film into it, use Edit With or Edit In.")
        }
        guard (try? Revision(of: target)) == revision else {
            throw EngineError(message: "\(target.lastPathComponent) changed in the host after it opened here. Send it again.")
        }
        guard rename(staged.path, target.path) == 0 else {
            throw EngineError(message: "Cannot write the result into \(target.lastPathComponent): \(String(cString: strerror(errno)))")
        }
        return try Revision(of: target)
    }
}
