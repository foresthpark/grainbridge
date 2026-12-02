// Apply: the full-resolution render, placing the result in Capture One, and re-edit of earlier results.
import CoreGraphics
import CoreImage
import Foundation

extension BridgeModel {
    /// Renders at full resolution and adds the result to Capture One (16-bit ProPhoto), or writes it into the
    /// TIFF a host handed over (in that TIFF's own colour space and bit depth).
    /// `confirmed` answers the question a re-edit of a changed file asks first (`HandedTIFF.changedSinceWritten`).
    func apply(confirmed: Bool = false) async {
        guard let image, let engine, let catalog, !isApplying, !isPlacing else { return }
        if image.handedTIFF?.changedSinceWritten == true {
            guard confirmed else { isConfirmingReplace = true; return }
            acceptHandedChanges()
        }
        isApplying = true
        errorMessage = nil
        defer { isApplying = false }
        do {
            // Placing uses whatever is selected in Capture One now, so make sure it is still the same image.
            // A handed TIFF's result goes into the host's own file instead, whatever is selected.
            let current = image.handedTIFF == nil ? try await CaptureOne.selection() : image.selection
            if image.handedTIFF == nil, current.imagePath != image.selection.imagePath {
                throw EngineError(message: "The selection in Capture One changed. Select \(image.selection.imagePath.lastPathComponent) again.")
            }
            let look = try look.validated(in: catalog)
            status = "Rendering at full resolution"
            let rendered = image.workFolder.appendingPathComponent("result-\(UUID().uuidString).tif")
            let space = image.handedTIFF?.colorSpace ?? "ProPhoto RGB"
            let render = try applyRenderCommand(look: look, image: image, outputSpace: space)
            let saveOptions: JSONValue = .object(["bit_depth": .number(Double(image.handedTIFF?.bitDepth ?? 16)),
                                                  "color_space": .string(space),
                                                  "copy_metadata": .bool(true), "jpeg_quality": .number(95)])
            let started = ContinuousClock.now
            defer { timings["Apply render and save"] = ContinuousClock.now - started }
            _ = try await engine.renderThenSave(render: render, save: ["output": .string(rendered.path), "save_options": saveOptions])
            // Apply asks for a display frame it never shows.
            try? FileManager.default.removeItem(atPath: render["preview_path"]?.string ?? "")
            // From the look captured above, so moving the slider during the render changes nothing.
            if let handed = image.handedTIFF, let strength = look.strength, strength < 1 {
                status = "Blending at \(Int((strength * 100).rounded()))% strength"
                try await blendStrength(strength, into: rendered, look: look, image: image, space: space,
                                        saveOptions: saveOptions, bitDepth: handed.bitDepth)
            }
            // The render is saved: the look counts as applied, whatever placing it in Capture One does next.
            recentLooks.add(look)
            if let handed = self.image?.handedTIFF {
                await writeBack(rendered, into: handed, snapshot: image.input) { id, preFilm, revision in
                    RenderRecord(output: handed.target.path, source: handed.target.path, sourceVariant: image.name, look: look,
                                 lockedEV: image.lockedEV[look.metering] ?? 0, cropFraction: 1,
                                 engine: RenderRecords.currentEngine, created: Date(), developedFrom: image.source,
                                 id: id, preFilm: preFilm.path, handedRevision: revision)
                }
                await renderLookThumbnails()
                return
            }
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
            placing = Task { await place(rendered, for: current, film: look.film, crop: crop, record: record) }
            await renderLookThumbnails()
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

    /// Swaps the result into the host's TIFF and records how it was made, for a re-edit. The first Apply keeps the
    /// photo as handed over (`snapshot`) as the pre-film copy; a clone on APFS, so it costs no time or space until
    /// the work folder goes. The host picks the change up itself.
    private func writeBack(_ rendered: URL, into handed: HandedTIFF, snapshot: URL,
                           record: @escaping (UUID, URL, HandedTIFF.Revision) -> RenderRecord) async {
        status = "Writing the film into \(handed.target.lastPathComponent)"
        let preFilmFolder = records.preFilmFolder
        do {
            // Re-encoding a full-size TIFF takes about a second: off the main thread. The metadata goes straight
            // into the staging file beside the target, so the swap is a rename. If anything fails, the host's
            // file is left as it was (a pre-film copy made on the way is pruned at the next launch).
            let (id, preFilm, revision) = try await Task.detached {
                let id = UUID()
                let staged = stagingFile(beside: handed.target)
                defer {
                    try? FileManager.default.removeItem(at: rendered)
                    try? FileManager.default.removeItem(at: staged)
                }
                let preFilm = try handed.preFilm ?? {
                    let copy = preFilmFolder.appendingPathComponent("\(id.uuidString).tif")
                    try FileManager.default.createDirectory(at: preFilmFolder, withIntermediateDirectories: true)
                    try FileManager.default.copyItem(at: snapshot, to: copy)
                    return copy
                }()
                try HandedMetadata.copy(metadataFrom: handed.target, pixelsFrom: rendered, to: staged, renderID: id)
                return (id, preFilm, try handed.commit(staged))
            }.value
            noteWritten(revision, preFilm: preFilm)
            try? records.add(record(id, preFilm, revision))
            status = "Wrote the film into \(handed.target.lastPathComponent). Apply again, or open the file later, to change the look."
        } catch {
            status = nil
            errorMessage = error.localizedDescription
        }
    }

    /// Strength as Apply uses it: the look's, for a TIFF a host handed over; full strength anywhere else
    /// (the helper cannot save a full-resolution original for the raw route, HANDOFF 2026-12-01).
    var effectiveStrength: Double {
        image?.handedTIFF == nil ? 1 : look.strength ?? 1
    }

    /// Mixes the saved film result with the photo as handed over, in place. With grain on, a grain-free render
    /// carries the mix and the grain goes back on at full strength. The pixel work runs off the main actor.
    private func blendStrength(_ strength: Double, into rendered: URL, look: Look, image: OpenImage, space: String,
                               saveOptions: JSONValue, bitDepth: Int) async throws {
        guard let engine else { return }
        let started = ContinuousClock.now
        defer { timings["Apply strength blend"] = ContinuousClock.now - started }
        var withoutGrain: URL?
        if look.grainActive, Blend.keepsGrain {
            var grainFree = look
            grainFree.grainActive = false
            let render = try applyRenderCommand(look: grainFree, image: image, outputSpace: space)
            let file = image.workFolder.appendingPathComponent("result-\(UUID().uuidString)-nograin.tif")
            let renderStarted = ContinuousClock.now
            _ = try await engine.renderThenSave(render: render, save: ["output": .string(file.path), "save_options": saveOptions])
            timings["Apply grain-free render"] = ContinuousClock.now - renderStarted
            try? FileManager.default.removeItem(atPath: render["preview_path"]?.string ?? "")
            withoutGrain = file
        }
        let original = image.input, output = image.workFolder.appendingPathComponent("result-\(UUID().uuidString)-blended.tif")
        let grainFreeFile = withoutGrain
        defer {
            if let grainFreeFile { try? FileManager.default.removeItem(at: grainFreeFile) }
            try? FileManager.default.removeItem(at: output)
        }
        // A failed blend must not leave the unblended film behind for the next Apply to find.
        do { try await Task.detached(priority: .userInitiated) {
            guard let film = CIImage(contentsOf: rendered), let originalImage = CIImage(contentsOf: original) else {
                throw EngineError(message: "Could not read the result to blend it with the original.")
            }
            var blended = Blend.plain(film: film, original: originalImage, strength: strength)
            if let grainFreeFile {
                guard let filmWithoutGrain = CIImage(contentsOf: grainFreeFile) else {
                    throw EngineError(message: "Could not read the grain-free render.")
                }
                blended = try Blend.keepingGrain(film: film, filmWithoutGrain: filmWithoutGrain, original: originalImage,
                                                 strength: strength)
            }
            try Blend.writeTIFF(blended, to: output, colorSpaceOf: rendered, bitDepth: bitDepth)
            _ = try FileManager.default.replaceItemAt(rendered, withItemAt: output)
        }.value } catch {
            try? FileManager.default.removeItem(at: rendered)
            throw error
        }
    }

    /// The full-resolution render behind Apply. It must use the same locked EV as the preview.
    func applyRenderCommand(look: Look, image: OpenImage, outputSpace: String = "ProPhoto RGB") throws -> [String: JSONValue] {
        guard image.lockedEV[look.metering] != nil else { throw EngineError(message: "The exposure is not measured yet. Try again.") }
        var command = renderCommand(look: look, image: image, outputSpace: outputSpace)
        command["limit_preview"] = .bool(false)
        return command
    }
}
