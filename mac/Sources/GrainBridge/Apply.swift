// Apply: the full-resolution render, placing the result in Capture One, and re-edit of earlier results.
import CoreGraphics
import Foundation

extension BridgeModel {
    /// Renders at full resolution, saves 16-bit ProPhoto and adds the result to Capture One.
    func apply() async {
        guard let image, let engine, let catalog, !isApplying, !isPlacing else { return }
        isApplying = true
        errorMessage = nil
        defer { isApplying = false }
        do {
            // Placing uses whatever is selected in Capture One now, so make sure it is still the same image.
            // An Edit With result goes into Capture One's own file instead, whatever is selected.
            let current = image.editWithFile == nil ? try await CaptureOne.selection() : image.selection
            guard current.imagePath == image.selection.imagePath else {
                throw EngineError(message: "The selection in Capture One changed. Select \(image.selection.imagePath.lastPathComponent) again.")
            }
            let look = try look.validated(in: catalog)
            status = "Rendering at full resolution"
            let rendered = image.workFolder.appendingPathComponent("result-\(UUID().uuidString).tif")
            let render = try applyRenderCommand(look: look, image: image)
            let saveOptions: JSONValue = .object(["bit_depth": .number(16), "color_space": .string("ProPhoto RGB"),
                                                  "copy_metadata": .bool(true), "jpeg_quality": .number(95)])
            let started = ContinuousClock.now
            defer { timings["Apply render and save"] = ContinuousClock.now - started }
            _ = try await engine.renderThenSave(render: render, save: ["output": .string(rendered.path), "save_options": saveOptions])
            // A catalog import takes Capture One about 12 s for 40 MP (2026-11-25 timings), so it runs on its own.
            isPlacing = true
            status = "Adding the result to Capture One"
            let record = { (placed: URL) in
                RenderRecord(output: placed.path, source: current.imagePath.path, sourceVariant: current.variantName, look: look,
                             lockedEV: image.lockedEV[look.metering] ?? 0, cropFraction: image.cropFraction,
                             engine: RenderRecords.currentEngine, created: Date(),
                             developedFrom: image.source, whiteBalance: image.whiteBalance)
            }
            // A raw renders the whole frame: the source's Capture One crop goes onto the result, still adjustable.
            let crop = image.source == .raw ? current.cropRect.flatMap { $0.isFullFrame ? nil : $0 } : nil
            if let target = image.editWithFile {
                placing = Task { await writeBack(rendered, into: target, crop: crop, record: record) }
            } else {
                placing = Task { await place(rendered, for: current, film: look.film, crop: crop, record: record) }
            }
        } catch {
            status = nil
            errorMessage = error.localizedDescription
        }
    }

    /// The selected image is one of our results: restore the look it was made with and point to its source.
    /// ponytail: the user selects the source; selecting it for them needs a collection search in a catalog.
    func restore(_ record: RenderRecord) {
        if let catalog, let look = try? record.look.validated(in: catalog) {
            self.look = look
            look.save(to: defaults)
        }
        let source = URL(fileURLWithPath: record.source).lastPathComponent
        let film = catalog?.stock(record.look.film)?.name ?? record.look.film
        var message = "This is a Grain Bridge result of \(source) on \(film). Its settings are restored: select \(source) in Capture One and open it to re-edit."
        if record.engine != RenderRecords.currentEngine {
            message += " It was made with engine \(record.engine) and this app uses \(RenderRecords.currentEngine), so the result may differ."
        }
        status = message
    }

    private func place(_ rendered: URL, for selection: Selection, film: String, crop: CGRect?, record: (URL) -> RenderRecord) async {
        defer {
            try? FileManager.default.removeItem(at: rendered)
            isPlacing = false
        }
        do {
            let started = ContinuousClock.now
            let placed = try await CaptureOne.placeResult(rendered, for: selection, film: film)
            timings[selection.isSession ? "Place in session" : "Import into catalog"] = ContinuousClock.now - started
            try? records.add(record(placed))
            status = "Added \(placed.lastPathComponent) to Capture One. Grain placement can differ slightly if the same look is applied again."
            if let crop {
                do { try await CaptureOne.setCrop(crop, on: placed) }
                catch { status = "Added \(placed.lastPathComponent) to Capture One uncropped: \(error.localizedDescription) Crop it there like the original." }
            }
            await CaptureOne.addToAlbum(placed)
        } catch {
            status = nil
            errorMessage = error.localizedDescription
        }
    }

    /// The full-resolution render behind Apply. It must use the same locked EV as the preview.
    func applyRenderCommand(look: Look, image: OpenImage) throws -> [String: JSONValue] {
        guard image.lockedEV[look.metering] != nil else { throw EngineError(message: "The exposure is not measured yet. Try again.") }
        var command = renderCommand(look: look, image: image, outputSpace: "ProPhoto RGB")
        command["limit_preview"] = .bool(false)
        return command
    }
}
