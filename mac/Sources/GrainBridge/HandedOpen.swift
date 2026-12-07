// Opening files a host hands over (Open With, Edit With, Edit In), one or several at once, and re-editing a TIFF
// Grain Bridge already wrote into.
import Foundation

extension BridgeModel {
    /// Hosts hand several photos over as a burst of opens (one event or several); a quiet gap this long ends it.
    static let arrivalGap: Duration = .milliseconds(500)

    func openHandedFile(_ file: URL) async {
        // Freshness counts from arrival, not from whenever an Apply in progress lets this file open.
        let arrived = Date()
        handedArrivals.append(file)
        let position = handedArrivals.count
        try? await Task.sleep(for: Self.arrivalGap)
        // A later file of the same burst handles all of it.
        guard handedArrivals.count == position else { return }
        let burst = handedArrivals
        handedArrivals = []

        let request = UUID()
        pendingFileRequest = request
        if isApplying || isPlacing || isBatchRunning { status = "Waiting for the last Apply to finish" }
        while isOpening || isApplying || isPlacing || isBatchRunning {
            if isPlacing, let placing { await placing.value }
            else { try? await Task.sleep(for: .milliseconds(100)) }
            guard pendingFileRequest == request, !Task.isCancelled else { return }
        }
        pendingFileRequest = nil

        if burst.count > 1, let items = handedBatch(burst, arrived: arrived), case .handed(let first, let writable) = items[0].origin {
            batch = items
            isShowingBatch = true
            await openHanded(first, writable: writable)
            return
        }
        // A host's fresh TIFF, or any TIFF when Capture One is not there to describe it, opens as a handed TIFF.
        // ponytail: an older TIFF while Capture One runs is taken for a Capture One Open With, as before.
        let isFresh = HandedTIFF.isFresh(file, now: arrived)
        if let record = handedRecord(for: file) {
            await openHandedReedit(file, record: record, writable: isFresh)
        } else if isFresh || (ImageSource.isTIFF(file) && !isCaptureOneRunning()), records.record(forOutput: file) == nil {
            await openHandedTIFF(file, writable: isFresh)
        } else {
            await openSelected(handedFile: file)
        }
    }

    /// A handed TIFF, as a re-edit when Grain Bridge wrote it before.
    func openHanded(_ file: URL, writable: Bool) async {
        if let record = handedRecord(for: file) { await openHandedReedit(file, record: record, writable: writable) }
        else { await openHandedTIFF(file, writable: writable) }
    }

    /// A burst as a batch when every file is a TIFF handed over for editing; nil leaves it to the one-file path.
    func handedBatch(_ files: [URL], arrived: Date) -> [BatchItem]? {
        guard files.allSatisfy(ImageSource.isTIFF) else { return nil }
        let created = files.map { (try? $0.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast }
        let fresh = HandedTIFF.freshInGroup(created: created, arrived: arrived)
        guard zip(files, fresh).allSatisfy({ $1 || handedRecord(for: $0) != nil || !isCaptureOneRunning() }) else { return nil }
        return zip(files, fresh).map { BatchItem(origin: .handed($0, writable: $1)) }
    }

    /// The record of a Grain Bridge result in a handed TIFF, found by the tag it carries or by its path, when the
    /// photo's pre-film copy is still there to develop from.
    func handedRecord(for file: URL) -> RenderRecord? {
        guard ImageSource.isTIFF(file) else { return nil }
        let record = HandedMetadata.renderID(of: file).flatMap(records.record(id:)) ?? records.record(forOutput: file)
        guard let preFilm = record?.preFilm, FileManager.default.fileExists(atPath: preFilm) else { return nil }
        return record
    }

    /// Opens a host's TIFF without asking Capture One anything: the film develops from a private copy of its pixels.
    func openHandedTIFF(_ file: URL, writable: Bool) async {
        await openingHanded {
            let handed = try HandedTIFF.open(file, writable: writable)
            let workFolder = try self.newWorkFolder()
            // The snapshot, not the host's file, is what every render reads, so Apply A then B never stacks looks.
            let snapshot = workFolder.appendingPathComponent("handed.\(file.pathExtension)")
            // A host's TIFF can be hundreds of MB on another volume: copy it off the main thread.
            try await Task.detached { try FileManager.default.copyItem(at: file, to: snapshot) }.value
            // `.captureOneEdit` stands for "developed from the host's pixels, not a raw" for either host.
            try await self.open(input: snapshot, source: .captureOneEdit, workFolder: workFolder, selection: .handed(file),
                                handed: handed)
            return handed.isWritable
                ? "Apply writes the film into \(file.lastPathComponent)."
                : "\(file.lastPathComponent) opens for viewing only. To write film into it, use Edit With or Edit In."
        }
    }

    /// Opens a TIFF Grain Bridge wrote before, or a host's fresh copy of one: the look comes back and the film
    /// develops from the photo as it was before any film, so a new look replaces the old one instead of stacking.
    func openHandedReedit(_ file: URL, record: RenderRecord, writable: Bool) async {
        guard let preFilm = record.preFilm.map(URL.init(fileURLWithPath:)) else { return }
        await openingHanded {
            var handed = try HandedTIFF.open(file, writable: writable)
            let isOwnResult = URL(fileURLWithPath: record.output).standardizedFileURL == file.standardizedFileURL
            if isOwnResult {
                // Grain Bridge's own file: writable at any age (CLAUDE.md non-negotiable 6), after asking if it changed.
                handed.isWritable = true
                handed.changedSinceWritten = handed.revision != record.handedRevision
            }
            handed.preFilm = preFilm
            if let catalog = self.catalog, let restored = try? record.look.validated(in: catalog) {
                self.look = restored
                restored.save(to: self.defaults)
            }
            try await self.open(input: preFilm, source: .captureOneEdit, workFolder: try self.newWorkFolder(),
                                selection: .handed(file), handed: handed)
            let film = self.catalog?.stock(record.look.film)?.name ?? record.look.film
            guard handed.isWritable else {
                return "Restored \(film). \(file.lastPathComponent) opens for viewing only. To write film into it, use Edit With or Edit In."
            }
            var message = isOwnResult
                ? "Restored \(film). Apply replaces the film in \(file.lastPathComponent)."
                : "Restored \(film) on the photo as it was before the film. Edits made after the film are not included."
            if record.engine != RenderRecords.currentEngine {
                message += " It was made with engine \(record.engine), so the result may differ."
            }
            return message
        }
    }

    /// Closes the open image and makes the next one's work folder.
    private func newWorkFolder() throws -> URL {
        closeImage()
        let workFolder = CaptureOne.newExportFolder()
        try FileManager.default.createDirectory(at: workFolder, withIntermediateDirectories: true)
        return workFolder
    }

    /// The open flow shared by handed TIFFs: `body` opens the image and returns the status line.
    private func openingHanded(_ body: () async throws -> String) async {
        guard !isOpening, !isApplying, !isPlacing else { return }
        isOpening = true
        errorMessage = nil
        defer { isOpening = false }
        let started = ContinuousClock.now
        do {
            status = try await body()
            timings["Open (handed TIFF, measure, first preview)"] = ContinuousClock.now - started
        } catch {
            status = nil
            errorMessage = error.localizedDescription
        }
    }
}
