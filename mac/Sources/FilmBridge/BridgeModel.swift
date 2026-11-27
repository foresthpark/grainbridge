// The open, preview and apply flows, ported from app/src-tauri/src/lib.rs and app/src/App.tsx. The originals are in commit ebfb0c9.
import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import Observation

@Observable @MainActor
final class BridgeModel {
    /// Long edges the preview is rendered at: settled, and while a control moves (Phase 0g).
    static let settledLongEdge = 2400.0
    static let dragLongEdge = 1000.0
    static let zoomLevels = [1.0, 2.0, 4.0]
    static let defaultFilm = "kodak_portra_400"

    struct OpenImage {
        let selection: Selection
        let export: URL
        let name: String
        let width: Int
        let height: Int
        /// Long edge of the helper's capped preview frame; interactive scales are relative to it.
        let previewLongEdge: Double
        var lockedEV: [Metering: Double] = [:]
    }

    private(set) var catalog: Catalog?
    private(set) var image: OpenImage?
    var look = Look(film: BridgeModel.defaultFilm)
    private(set) var preview: CGImage?
    /// The result view's zoom over fit. The settled preview renders this much larger, so zoom shows real detail.
    private(set) var zoom = 1.0
    /// The unrendered image at EV 0. Views show it with `originalEV` applied, as Python's prophoto_to_srgb did.
    private(set) var original: CGImage?
    private(set) var isOpening = false
    private(set) var isRendering = false
    var isApplying = false
    /// Capture One is importing an applied result. Previews keep working; Open and Apply wait for it.
    var isPlacing = false
    /// The running import into Capture One, so a batch can wait for it.
    var placing: Task<Void, Never>?
    /// The batch being applied, if any (Batch.swift).
    var batch: [BatchItem] = []
    var isBatchRunning = false
    var isBatchCancelled = false
    var status: String?
    var errorMessage: String?
    private(set) var backend: String?
    /// The grain loupe, when shown (Loupe.swift).
    var loupe: Loupe?
    /// Looks pinned for this image, shown side by side in the compare grid (Compare.swift).
    var snapshots: [Snapshot] = []
    /// Film id to its small render on the open image (Thumbnails.swift).
    var thumbnails: [String: CGImage] = [:]
    var thumbnailKey: ThumbnailKey?
    /// The last time each stage took, for Help > Copy diagnostics.
    var timings: [String: Duration] = [:]
    /// The export decoded once for cutting loupe crops. Freed when another image opens.
    var exportPixels: CGImage?

    /// Where the last look is kept between launches.
    let defaults: UserDefaults

    private(set) var engine: EngineClient?
    let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("film-bridge-\(UUID().uuidString)")
    private var frameCounter = 0

    /// How each applied result was made, for re-edit.
    let records: RenderRecords
    let presetStore: PresetStore
    var presets: [Preset] = []

    init(defaults: UserDefaults = .standard, records: RenderRecords = RenderRecords(file: RenderRecords.defaultFile),
         presets: PresetStore = PresetStore(folder: PresetStore.defaultFolder, scripts: PresetStore.captureOneScripts)) {
        self.defaults = defaults
        self.records = records
        presetStore = presets
    }

    var originalEV: Double { image.flatMap { $0.lockedEV[look.metering] } ?? 0 }

    private var startup: Task<Void, Never>?

    /// Starts the engine once and clears exports left by a crash. Later calls wait for that first start,
    /// so a launch from Capture One's Scripts menu can open the image as soon as the engine is ready.
    func start() async {
        if startup == nil { startup = Task { await startEngine() } }
        await startup?.value
    }

    private func startEngine() async {
        try? FileManager.default.removeItem(at: CaptureOne.exportsFolder)
        do {
            try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
            let engine = EngineClient(paths: try EnginePaths.locate())
            self.engine = engine
            let catalog = Catalog(try await engine.catalog())
            self.catalog = catalog
            reloadPresets()
            if let saved = Look.saved(from: defaults), let valid = try? saved.validated(in: catalog) { look = valid }
        } catch { errorMessage = error.localizedDescription }
    }

    /// Stops the engine and deletes every export, so no full-resolution copy outlives the app.
    func stop() {
        engine?.stop()
        try? FileManager.default.removeItem(at: CaptureOne.exportsFolder)
        try? FileManager.default.removeItem(at: scratch)
    }

    /// Exports the image selected in Capture One at full resolution and shows it.
    func openSelected() async {
        guard !isOpening, !isApplying, !isPlacing else { return }
        isOpening = true
        errorMessage = nil
        defer { isOpening = false }
        let openStarted = ContinuousClock.now
        do {
            status = "Exporting from Capture One"
            let selection = try await CaptureOne.selection()
            if let record = records.record(forOutput: selection.imagePath) {
                restore(record)
                return
            }
            if let previous = image { try? FileManager.default.removeItem(at: previous.export.deletingLastPathComponent()) }
            image = nil
            thumbnails = [:]
            thumbnailKey = nil
            hideLoupe()
            exportPixels = nil
            let export = try await CaptureOne.exportFull(to: CaptureOne.newExportFolder())
            try await open(export: export, selection: selection)
            timings["Open (export, measure, first preview)"] = ContinuousClock.now - openStarted
            status = "Edits made in Capture One after opening need Open again"
        } catch {
            status = nil
            errorMessage = error.localizedDescription
        }
    }

    /// Opens an exported TIFF: locks the EV, renders the original and the first preview.
    func open(export: URL, selection: Selection) async throws {
        guard let engine, let catalog else { throw EngineError(message: "The image engine is not running") }
        look = try look.validated(in: catalog)
        status = "Measuring exposure"
        let (_, reply) = try await engine.request(originalCommand(export: export))
        original = try loadFrame(reply)
        let previewLongEdge = Double(max(reply["width"].int, reply["height"].int))
        // The reply is the capped preview frame; the export's own header has the full size.
        let properties = CGImageSourceCreateWithURL(export as CFURL, nil)
            .flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) } as? [CFString: Any]
        image = OpenImage(selection: selection, export: export,
                          name: selection.variantName.isEmpty ? export.deletingPathExtension().lastPathComponent : selection.variantName,
                          width: properties?[kCGImagePropertyPixelWidth] as? Int ?? reply["width"].int,
                          height: properties?[kCGImagePropertyPixelHeight] as? Int ?? reply["height"].int,
                          previewLongEdge: previewLongEdge)
        try await lockExposure()
        await renderPreview()
        await loadSnapshots()
        await renderThumbnails()
    }

    /// Batch "shared exposure": every image renders at one EV instead of its own measurement.
    func useLockedEV(_ ev: Double) {
        image?.lockedEV[look.metering] = ev
    }

    /// Call after any change to `look`. `isDragging` renders a smaller frame; call again with false when it settles.
    func lookChanged(isDragging: Bool = false) async {
        guard let catalog else { return }
        do { look = try look.validated(in: catalog) } catch { errorMessage = error.localizedDescription; return }
        look.save(to: defaults)
        guard image != nil else { return }
        do { try await lockExposure() } catch { errorMessage = error.localizedDescription; return }
        await renderPreview(isDragging: isDragging)
        if !isDragging { await renderThumbnails() }
    }

    func setZoom(_ level: Double) async {
        guard level != zoom else { return }
        zoom = level
        await renderPreview()
    }

    /// Measures the locked EV once per image and metering with upstream's own metering in the engine (Phase 0e).
    /// The one place to change if the EV should come from somewhere else.
    func lockExposure(for measured: Look? = nil) async throws {
        let target = measured ?? look
        guard let current = image, current.lockedEV[target.metering] == nil, let engine, let catalog else { return }
        var command = renderCommand(look: target, image: current, outputSpace: "sRGB")
        command["params"] = Look.params(defaults: catalog.defaults, overrides: target.meteringOverrides())
        command["interactive_scale"] = .number(Self.dragLongEdge / current.previewLongEdge)
        let (_, reply) = try await engine.request(command)
        try? FileManager.default.removeItem(atPath: command["preview_path"]?.string ?? "")
        image?.lockedEV[target.metering] = reply["film_histogram.ev"].double
    }

    private func renderPreview(isDragging: Bool = false) async {
        guard let current = image, let engine, current.lockedEV[look.metering] != nil else { return }
        isRendering = true
        defer { isRendering = false }
        var command = renderCommand(look: look, image: current, outputSpace: "sRGB")
        let target = isDragging ? Self.dragLongEdge : Self.settledLongEdge * zoom
        if target < current.previewLongEdge { command["interactive_scale"] = .number(target / current.previewLongEdge) }
        do {
            let started = ContinuousClock.now
            guard let (_, reply) = try await engine.latestRequest(command) else { return }
            timings[isDragging ? "Preview while dragging" : "Preview settled"] = ContinuousClock.now - started
            preview = try loadFrame(reply, path: command["preview_path"]!.string)
            backend = reply["backend"].string
            // A render that works again (say after the engine restarted) clears the last error.
            errorMessage = nil
        } catch { errorMessage = error.localizedDescription }
        await renderLoupe()
    }

    /// Previews, loupe crops and Apply always render at the image's locked EV for the look's metering.
    /// A loupe crop scales the film format by its share of the frame, so grain keeps its size.
    func renderCommand(look: Look, image: OpenImage, outputSpace: String, loupe: Loupe? = nil) -> [String: JSONValue] {
        let cropFraction = image.selection.cropFraction * (loupe?.fraction ?? 1)
        let overrides = look.overrides(lockedEV: image.lockedEV[look.metering] ?? 0, cropFraction: cropFraction, outputSpace: outputSpace)
        let input = loupe?.input ?? image.export
        return ["command": .string("render"), "input": .string(input.path), "film": .string(look.film),
                "paper": .string(look.helperPaper(in: catalog!)),
                "params": Look.params(defaults: catalog!.defaults, overrides: overrides),
                "limit_preview": .bool(true), "preview_path": .string(nextFramePath())]
    }

    func originalCommand(export: URL) -> [String: JSONValue] {
        let overrides = look.overrides(lockedEV: 0, cropFraction: 1, outputSpace: "sRGB")
        return ["command": .string("original"), "input": .string(export.path),
                "params": Look.params(defaults: catalog!.defaults, overrides: overrides),
                "limit_preview": .bool(true), "preview_path": .string(nextFramePath())]
    }

    /// A new file per frame, so a queued render never overwrites one still being read.
    func nextFramePath() -> String {
        frameCounter += 1
        return scratch.appendingPathComponent("frame-\(frameCounter).rgba").path
    }

    private var lastFramePath: String { scratch.appendingPathComponent("frame-\(frameCounter).rgba").path }

    func loadFrame(_ reply: JSONValue, path: String? = nil) throws -> CGImage {
        let path = path ?? lastFramePath
        defer { try? FileManager.default.removeItem(atPath: path) }
        return try Frame.image(rgba: Data(contentsOf: URL(fileURLWithPath: path)), width: reply["width"].int, height: reply["height"].int)
    }
}
