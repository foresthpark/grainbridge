// Compare grid and snapshots (IMPLEMENTATION Step 14): up to four looks pinned per image, rendered side by side.
import CoreGraphics
import Foundation

struct Snapshot: Identifiable {
    let id = UUID()
    let look: Look
    /// Blended at the look's strength once here, so the grid and its export don't blend per redraw.
    var frame: CGImage?
    /// The loupe crop in this look, so the grid can compare the same 100% region across looks.
    var loupeFrame: CGImage?
}

extension BridgeModel {
    static let maxSnapshots = 4
    /// Grid cells are small, so snapshots render smaller than the settled preview.
    static let snapshotLongEdge = 1200.0
    private static let snapshotsKey = "snapshots"

    var canAddSnapshot: Bool { image != nil && snapshots.count < Self.maxSnapshots && !snapshots.contains { $0.look == look } }

    /// Pins the current look for this image. Kept across launches, per image.
    func addSnapshot() async {
        guard canAddSnapshot else { return }
        snapshots.append(Snapshot(look: look, frame: displayedPreview ?? preview))
        saveSnapshots()
        await renderSnapshot(snapshots[snapshots.count - 1].id)
        await renderSnapshotLoupes()
    }

    /// Replaces the grid with this look on each of its film's compare papers, at each paper's default development,
    /// and asks the canvas to show the grid.
    func compareAllPapers() async {
        guard image != nil, let catalog, let film = catalog.stock(look.film) else { return }
        let papers = catalog.comparePapers(for: film, limit: Self.maxSnapshots)
        guard !papers.isEmpty else { return }
        snapshots = papers.map { paper in
            var pinned = look
            pinned.paper = paper
            pinned.printDevelopmentMinutes = nil
            return Snapshot(look: pinned)
        }
        saveSnapshots()
        gridRequest += 1
        status = "Replaced the grid with \(papers.count) papers."
        for snapshot in snapshots { await renderSnapshot(snapshot.id) }
        await renderSnapshotLoupes()
    }

    func removeSnapshot(_ snapshot: Snapshot) {
        snapshots.removeAll { $0.id == snapshot.id }
        saveSnapshots()
    }

    /// Makes a pinned look the current one; the window re-renders through `lookChanged`.
    func restoreSnapshot(_ snapshot: Snapshot) {
        look = snapshot.look
    }

    /// The image's saved snapshots, rendered. Called when an image opens.
    func loadSnapshots() async {
        guard let key = image?.selection.imagePath.path, let catalog else { snapshots = []; return }
        let saved = (defaults.data(forKey: Self.snapshotsKey)).flatMap { try? JSONDecoder().decode([String: [Look]].self, from: $0) }
        snapshots = (saved?[key] ?? []).compactMap { try? $0.validated(in: catalog) }.map { Snapshot(look: $0) }
        for snapshot in snapshots { await renderSnapshot(snapshot.id) }
    }

    private func renderSnapshot(_ id: UUID) async {
        guard let snapshot = snapshots.first(where: { $0.id == id }), let current = image, let engine else { return }
        do {
            try await lockExposure(for: snapshot.look)
            guard let image else { return }
            var command = renderCommand(look: snapshot.look, image: image, outputSpace: "sRGB")
            if Self.snapshotLongEdge < current.previewLongEdge {
                command["interactive_scale"] = .number(Self.snapshotLongEdge / current.previewLongEdge)
            }
            let (_, reply) = try await engine.request(command)
            let frame = try loadFrame(reply, path: command["preview_path"]!.string)
            if let index = snapshots.firstIndex(where: { $0.id == id }) {
                snapshots[index].frame = blended(frame, strength: snapshot.look.strength)
            }
        } catch { errorMessage = error.localizedDescription }
    }

    private func saveSnapshots() {
        guard let key = image?.selection.imagePath.path else { return }
        var saved = defaults.data(forKey: Self.snapshotsKey).flatMap { try? JSONDecoder().decode([String: [Look]].self, from: $0) } ?? [:]
        saved[key] = snapshots.isEmpty ? nil : snapshots.map(\.look)
        if let data = try? JSONEncoder().encode(saved) { defaults.set(data, forKey: Self.snapshotsKey) }
    }
}
