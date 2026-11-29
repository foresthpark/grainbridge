// Capture One's Edit With round trip (Forest, 2026-11-28). Capture One renders a TIFF of the variant next to the
// original and adds it to the original's own collection, with no import (so no Recent Imports entry), then hands
// it over. Grain Bridge develops as usual and Apply writes the result into that TIFF, which Capture One picks up
// (checked in c1-spike-catalog, 2026-11-28). This is CLAUDE.md non-negotiable 6's one exception to never
// overwriting. The TIFF itself is Capture One's normal render, not a Linear Response export, so it is only the
// destination: the film develops from the raw, or from the usual export of the edit.
import CoreGraphics
import Foundation

extension BridgeModel {
    /// Capture One creates its Edit With file moments before handing it over; an older file is an Open With.
    static let editWithWindow: TimeInterval = 120

    /// Whether a handed-over file is Capture One's new Edit With TIFF: a TIFF made in the last two minutes that is
    /// not one of our own results. Edit With can also make PSD or JPEG, which a TIFF result cannot replace.
    func isEditWithHandover(_ file: URL, now: Date = Date()) -> Bool {
        guard ["tif", "tiff"].contains(file.pathExtension.lowercased()), records.record(forOutput: file) == nil,
              let created = try? file.resourceValues(forKeys: [.creationDateKey]).creationDate
        else { return false }
        return now.timeIntervalSince(created) < Self.editWithWindow
    }

    /// The camera raw the Edit With TIFF was made from: Capture One names it after the image, in the same folder.
    /// ponytail: by name only; an Edit With naming setting that changes the name sends it to the edit route.
    static func sourceRaw(beside tiff: URL) -> URL? {
        let stem = tiff.deletingPathExtension().lastPathComponent
        let siblings = (try? FileManager.default.contentsOfDirectory(at: tiff.deletingLastPathComponent(),
                                                                       includingPropertiesForKeys: nil)) ?? []
        return siblings.first { $0.deletingPathExtension().lastPathComponent == stem && ImageSource.isRaw($0) }
    }

    /// What to develop for an Edit With handover. Capture One may have selected the new TIFF rather than the image
    /// it was made from; then the raw beside it stands in, with its own crop (its first variant).
    func editWithSource(_ selection: Selection, file: URL) async throws -> Selection {
        guard selection.imagePath == file, let raw = Self.sourceRaw(beside: file) else { return selection }
        return try await CaptureOne.selection(ofImageAt: raw)
    }

    /// Swaps the result in for Capture One's Edit With file in one rename, so Capture One never reads half a file.
    static func replace(_ target: URL, with rendered: URL) throws {
        let partial = target.appendingPathExtension("partial")
        try? FileManager.default.removeItem(at: partial)
        try FileManager.default.copyItem(at: rendered, to: partial)
        guard rename(partial.path, target.path) == 0 else {
            try? FileManager.default.removeItem(at: partial)
            throw EngineError(message: "Cannot write the result into \(target.lastPathComponent): \(String(cString: strerror(errno)))")
        }
    }

    func writeBack(_ rendered: URL, into target: URL, crop: CGRect?, record: (URL) -> RenderRecord) async {
        defer {
            try? FileManager.default.removeItem(at: rendered)
            isPlacing = false
        }
        do {
            try Self.replace(target, with: rendered)
            try? records.add(record(target))
            status = "Wrote the film into \(target.lastPathComponent) in Capture One. Apply again to replace it with another look."
            if let crop {
                do { try await CaptureOne.setCrop(crop, on: target) }
                catch { status = "Wrote \(target.lastPathComponent) uncropped: \(error.localizedDescription) Crop it there like the original." }
            }
            await CaptureOne.addToAlbum(target)
        } catch {
            status = nil
            errorMessage = error.localizedDescription
        }
    }
}
