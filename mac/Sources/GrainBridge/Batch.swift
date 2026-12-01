// Quick apply and batch (IMPLEMENTATION Steps 18 and 19): one look applied to every selected image,
// one at a time, through the same Open and Apply flow as the window.
import AppKit
import Foundation
import UserNotifications

struct BatchItem: Identifiable, Equatable {
    enum State: Equatable {
        case waiting, working(String), done(String), failed(String), cancelled
    }

    /// A variant selected in Capture One, or a TIFF a host handed over (several photos sent at once).
    enum Origin: Equatable {
        case captureOne(SelectedVariant)
        case handed(URL, writable: Bool)
    }

    let origin: Origin
    var state = State.waiting

    var id: String {
        switch origin {
        case .captureOne(let variant): variant.id
        case .handed(let file, _): file.path
        }
    }

    var name: String {
        switch origin {
        case .captureOne(let variant): variant.name
        case .handed(let file, _): file.deletingPathExtension().lastPathComponent
        }
    }

    /// Disk space its result takes: 16-bit RGB for a Capture One result, the file's own size for a handed TIFF.
    var resultBytes: Int64 {
        switch origin {
        case .captureOne(let variant): Int64(variant.pixels) * 6
        case .handed(let file, _): Int64((try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.int64Value ?? 0)
        }
    }

    var isHanded: Bool { if case .handed = origin { true } else { false } }
}

/// Per image: each image renders at its own measured exposure. Shared: all at the first image's.
enum ExposurePolicy: String, CaseIterable {
    case perImage = "Each image's own", shared = "Shared, from the first image"
}

extension BridgeModel {
    /// Bytes a batch needs: every result (16-bit RGB) plus the largest export and result in flight.
    nonisolated static func batchBytesNeeded(_ variants: [SelectedVariant]) -> Int64 {
        batchBytesNeeded(results: variants.map { BatchItem(origin: .captureOne($0)).resultBytes })
    }

    nonisolated static func batchBytesNeeded(results: [Int64]) -> Int64 {
        results.reduce(0, +) + 2 * (results.max() ?? 0)
    }

    /// Reads the selection into a waiting batch, without starting it.
    func prepareBatch() async {
        errorMessage = nil
        do { batch = try await CaptureOne.selectedVariants().map { BatchItem(origin: .captureOne($0)) } }
        catch { batch = []; errorMessage = error.localizedDescription }
    }

    /// Applies `look` to the batch's images (all, or only `ids`). Quick apply is this with a preset's look on the
    /// Capture One selection; several TIFFs handed over at once come as a ready batch.
    func runBatch(look batchLook: Look, policy: ExposurePolicy, only ids: Set<String>? = nil) async {
        guard !isBatchRunning, !isApplying, !isPlacing else { return }
        if ids == nil || batch.isEmpty { await prepareBatch() }
        let selectedIDs = batch.map(\.id)
        let todo = batch.indices.filter { ids?.contains(batch[$0].id) ?? true }
        guard !todo.isEmpty else { return }
        if let shortfall = diskShortfall(for: todo.map { batch[$0] }) {
            errorMessage = shortfall
            return
        }
        isBatchRunning = true
        isBatchCancelled = false
        defer { isBatchRunning = false }
        todo.forEach { batch[$0].state = .waiting }
        var sharedEV: Double?
        for index in todo {
            if isBatchCancelled { batch[index].state = .cancelled; continue }
            batch[index].state = .working("Opening")
            do {
                look = batchLook
                let previousOpen = image?.workFolder
                switch batch[index].origin {
                case .captureOne:
                    try await CaptureOne.select([batch[index].id])
                    await openSelected()
                case .handed(let file, let writable):
                    await openHanded(file, writable: writable)
                    // A re-edit restores its own look; the batch's look goes on instead.
                    look = batchLook
                    try await lockExposure()
                }
                // A Capture One result opens as a re-edit (look restored, nothing exported), so it is skipped.
                guard let image, image.workFolder != previousOpen, errorMessage == nil else {
                    throw EngineError(message: errorMessage ?? status ?? "Could not open")
                }
                if image.handedTIFF?.changedSinceWritten == true {
                    throw EngineError(message: "It changed since Grain Bridge wrote it. Open it on its own to replace it.")
                }
                if policy == .shared {
                    if let sharedEV { useLockedEV(sharedEV) } else { sharedEV = image.lockedEV[look.metering] }
                }
                batch[index].state = .working("Applying")
                await apply()
                await placing?.value
                if let errorMessage { throw EngineError(message: errorMessage) }
                batch[index].state = .done(status ?? "Added")
            } catch {
                batch[index].state = .failed(error.localizedDescription)
                errorMessage = nil
            }
        }
        // Give the user back the selection they started with.
        if !batch.contains(where: \.isHanded) { try? await CaptureOne.select(selectedIDs) }
        notifyBatchFinished()
    }

    func cancelBatch() {
        isBatchCancelled = true
    }

    /// Nil when the destination volume has room, else the message to show.
    private func diskShortfall(for items: [BatchItem]) -> String? {
        let needed = Self.batchBytesNeeded(results: items.map(\.resultBytes))
        let volume = (image?.selection.capturesFolder ?? CaptureOne.stagingFolder).deletingLastPathComponent()
        guard let free = try? volume.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage, free < needed else { return nil }
        let format = ByteCountFormatter()
        return "The batch needs about \(format.string(fromByteCount: needed)) and \(format.string(fromByteCount: free)) is free."
    }

    /// A system notification when Grain Bridge is in the background, since quick apply runs without the window.
    private func notifyBatchFinished() {
        let done = batch.filter { if case .done = $0.state { true } else { false } }.count
        let failed = batch.filter { if case .failed = $0.state { true } else { false } }.count
        status = "Applied to \(done) of \(batch.count) images" + (failed > 0 ? ", \(failed) failed" : "")
        // UNUserNotificationCenter needs an app bundle; swift test has none.
        guard Bundle.main.bundleURL.pathExtension == "app", !NSApp.isActive else { return }
        let content = UNMutableNotificationContent()
        content.title = failed > 0 ? "Grain Bridge finished with errors" : "Grain Bridge finished"
        content.body = status ?? ""
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert]) { granted, _ in
            guard granted else { return }
            center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
        }
    }
}
