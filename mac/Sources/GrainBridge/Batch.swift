// Quick apply and batch (IMPLEMENTATION Steps 18 and 19): one look applied to every selected image,
// one at a time, through the same Open and Apply flow as the window.
import AppKit
import Foundation
import UserNotifications

struct BatchItem: Identifiable, Equatable {
    enum State: Equatable {
        case waiting, working(String), done(String), failed(String), cancelled
    }

    let variant: SelectedVariant
    var state = State.waiting
    var id: String { variant.id }
}

/// Per image: each image renders at its own measured exposure. Shared: all at the first image's.
enum ExposurePolicy: String, CaseIterable {
    case perImage = "Each image's own", shared = "Shared, from the first image"
}

extension BridgeModel {
    /// Bytes a batch needs: every result (16-bit RGB) plus the largest export and result in flight.
    nonisolated static func batchBytesNeeded(_ variants: [SelectedVariant]) -> Int64 {
        let bytesPerPixel: Int64 = 6
        let results = variants.reduce(Int64(0)) { $0 + Int64($1.pixels) * bytesPerPixel }
        return results + 2 * Int64(variants.map(\.pixels).max() ?? 0) * bytesPerPixel
    }

    /// Reads the selection into a waiting batch, without starting it.
    func prepareBatch() async {
        errorMessage = nil
        do { batch = try await CaptureOne.selectedVariants().map { BatchItem(variant: $0) } }
        catch { batch = []; errorMessage = error.localizedDescription }
    }

    /// Applies `look` to the selected images (all, or only `ids`). Quick apply is this with a preset's look.
    func runBatch(look batchLook: Look, policy: ExposurePolicy, only ids: Set<String>? = nil) async {
        guard !isBatchRunning, !isApplying, !isPlacing else { return }
        if ids == nil || batch.isEmpty { await prepareBatch() }
        let selectedIDs = batch.map(\.id)
        let todo = batch.indices.filter { ids?.contains(batch[$0].id) ?? true }
        guard !todo.isEmpty else { return }
        if let shortfall = diskShortfall(for: todo.map { batch[$0].variant }) {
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
                try await CaptureOne.select([batch[index].id])
                look = batchLook
                let previousOpen = image?.workFolder
                await openSelected()
                // A Grain Bridge result opens as a re-edit (look restored, nothing exported), so it is skipped.
                guard let image, image.workFolder != previousOpen, errorMessage == nil else {
                    throw EngineError(message: errorMessage ?? status ?? "Could not open")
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
        try? await CaptureOne.select(selectedIDs)
        notifyBatchFinished()
    }

    func cancelBatch() {
        isBatchCancelled = true
    }

    /// Nil when the destination volume has room, else the message to show.
    private func diskShortfall(for variants: [SelectedVariant]) -> String? {
        let needed = Self.batchBytesNeeded(variants)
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
