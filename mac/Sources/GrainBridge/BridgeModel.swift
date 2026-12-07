// The open, preview and apply flows, ported from app/src-tauri/src/lib.rs and app/src/App.tsx. The originals are in commit ebfb0c9.
import CoreGraphics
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
        let source: ImageSource
        /// What the helper reads: the original raw (read only, never written or deleted; CLAUDE.md
        /// non-negotiable 6) or the Capture One export inside `workFolder`.
        let input: URL
        /// Ours: exports, results and loupe crops for this image. The only folder deleted when it closes.
        let workFolder: URL
        let name: String
        let width: Int
        let height: Int
        /// Long edge of the helper's capped preview frame; interactive scales are relative to it.
        let previewLongEdge: Double
        var lockedEV: [Metering: Double] = [:]
        /// The raw's white balance matched to Capture One's, as helper params (raw only; nil means as shot).
        var whiteBalance: WhiteBalance?
        var whiteBalanceNote: String?
        /// The TIFF a host handed over (Edit With, Edit In): the film develops from its pixels and Apply writes into it.
        var handedTIFF: HandedTIFF?

        /// The image's own helper settings on top of the look: the raw's matched white balance (which also keeps
        /// the helper to one decode), a handed TIFF's colour space.
        var helperOverrides: [String: JSONValue] {
            var fields: [String: JSONValue] = [:]
            if let whiteBalance { fields["io.raw_white_balance"] = whiteBalance.param }
            if let handedTIFF { fields.merge(handedTIFF.helperOverrides) { $1 } }
            return fields
        }

        /// Grain and halation scale by the developed frame's share of the full frame. A raw develops whole.
        var cropFraction: Double { source == .raw ? 1 : selection.cropFraction }
    }

    private(set) var catalog: Catalog?
    private(set) var image: OpenImage?
    var look = Look(film: BridgeModel.defaultFilm)
    private(set) var preview: CGImage?
    /// The result view's zoom over fit. The settled preview renders this much larger, so zoom shows real detail.
    private(set) var zoom = 1.0
    /// The unrendered image at EV 0. Views show it with `originalEV` applied, as Python's prophoto_to_srgb did.
    private(set) var original: CGImage?
    /// The preview rendered without grain, for strength's exact blend (Strength.swift), and the look it shows.
    var previewWithoutGrain: CGImage?
    var previewWithoutGrainLook: Look?
    /// The look (strength aside) of the settled preview on screen, so a strength change alone renders nothing.
    var settledPreviewLook: Look?
    /// The preview as shown, strength included; remade by `updateDisplayedPreview` (Strength.swift).
    var displayedPreview: CGImage?
    /// Bumped to make the canvas show the compare grid (Compare papers).
    var gridRequest = 0
    /// "About this film" is open in the right column (StockInfo.swift).
    var isShowingFilmInfo = false
    /// The last looks applied (RecentLooks.swift).
    var recentLooks: RecentLooks
    /// Preset and recent looks rendered small on the open photo, by their thumbnail-ruled look (LookThumbnails.swift).
    var lookThumbnails: [Look: CGImage] = [:]
    /// Starred films, first in the stock list (Favourites.swift).
    var favourites: Favourites
    /// Recent settled previews of the open photo (PreviewCache.swift).
    @ObservationIgnored var previewCache = PreviewCache()
    /// Counts preview requests, so a render that finishes after a newer request (say a cache hit) doesn't replace it.
    @ObservationIgnored private var previewGeneration = 0
    /// Settled looks of the open photo, for undo, redo and A/B swap (LookHistory.swift).
    var history = LookHistory(start: Look(film: BridgeModel.defaultFilm))
    /// Thumbnails at the current strength, by film id; empty at full strength (Strength.swift).
    var blendedThumbnails: [String: CGImage] = [:]
    /// The strength `blendedThumbnails` was blended at, so a settled change that keeps it skips the 75 blends.
    @ObservationIgnored var blendedThumbnailsStrength: Double?
    var isOpening = false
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
    var isShowingBatch = false
    /// Apply's question before replacing a re-edited file that changed since Grain Bridge wrote it.
    var isConfirmingReplace = false
    var status: String?
    var errorMessage: String?
    /// A newer release found by the update check (Updates.swift), shown as a banner.
    var availableUpdate: AvailableRelease?
    var isAskingUpdateConsent = false
    /// GitHub's releases list; replaced in tests.
    var fetchReleases: () async throws -> Data = Updates.fetch
    private(set) var backend: String?
    /// The grain loupe, when shown (Loupe.swift).
    var loupe: Loupe?
    /// Looks pinned for this image, shown side by side in the compare grid (Compare.swift).
    var snapshots: [Snapshot] = []
    /// Film id to its small render on the open image (Thumbnails.swift).
    var thumbnails: [String: CGImage] = [:]
    var thumbnailKey: ThumbnailKey?
    /// The selected film's development times its thumbnail was drawn with (Thumbnails.swift).
    var thumbnailDevelopment: [Double?] = []
    /// The last time each stage took, for Help > Copy diagnostics.
    var timings: [String: Duration] = [:]
    /// The export decoded once for cutting loupe crops. Freed when another image opens.
    var exportPixels: CGImage?

    /// The white balance match's links to Capture One. Tests replace them, so they never touch a real document.
    var isCaptureOneRunning: () -> Bool = { CaptureOne.isRunning }
    var exportWhiteBalanceReference: (URL) async throws -> URL = { folder in
        try await CaptureOne.export(recipe: CaptureOne.proxyRecipe, to: folder)
    }

    /// Where the last look is kept between launches.
    let defaults: UserDefaults

    private(set) var engine: EngineClient?
    let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("grain-bridge-\(UUID().uuidString)")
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
        favourites = Favourites(defaults: defaults)
        recentLooks = RecentLooks(defaults: defaults)
    }

    /// A handed TIFF's Before is the host's edit exactly as the host shows it, so it gets no metering EV.
    var originalEV: Double {
        guard let image, image.handedTIFF == nil else { return 0 }
        return image.lockedEV[look.metering] ?? 0
    }

    private var startup: Task<Void, Never>?

    /// Starts the engine once and clears exports left by a crash. Later calls wait for that first start,
    /// so a launch from Capture One's Scripts menu can open the image as soon as the engine is ready.
    func start() async {
        if startup == nil { startup = Task { await startEngine() } }
        await startup?.value
    }

    private func startEngine() async {
        EarlierNamesMigration.run(defaults: defaults)
        presetStore.installOpenEntries(from: Bundle.main.url(forResource: "capture-one", withExtension: nil))
        // Only an app bundle: `swift test` and `swift run` have no stable path to put in Lightroom's preset.
        if Bundle.main.bundleURL.pathExtension == "app" {
            LightroomPreset.install(lightroom: Hosts.lightroomFolder,
                                    template: Bundle.main.url(forResource: "Grain Bridge", withExtension: "lrtemplate"),
                                    appPath: Bundle.main.bundlePath)
        }
        records.prunePreFilm()
        try? FileManager.default.removeItem(at: CaptureOne.exportsFolder)
        do {
            try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
            let engine = EngineClient(paths: try EnginePaths.locate())
            self.engine = engine
            let catalog = Catalog(try await engine.catalog(), ownStocks: Catalog.ownStocks(in: Catalog.bundledStocksFolder))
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

    /// The helper could not decode the raw (a camera its decoders do not know); `openSelected` opens the edit instead.
    struct RawUnreadable: LocalizedError {
        let message: String
        var errorDescription: String? { "The raw could not be read: \(message)" }
    }

    /// The newest handed-file request; an older one still waiting gives way to it (HandedOpen.swift).
    var pendingFileRequest: UUID?
    /// Files handed over in the current burst, gathered before deciding between one image and a batch.
    var handedArrivals: [URL] = []

    /// Opens the image selected in Capture One from `source` (the Settings default when nil) and shows it.
    func openSelected(source requested: ImageSource? = nil, handedFile: URL? = nil) async {
        guard !isOpening, !isApplying, !isPlacing else { return }
        isOpening = true
        errorMessage = nil
        defer { isOpening = false }
        let openStarted = ContinuousClock.now
        do {
            status = "Reading the selection in Capture One"
            if let handedFile, let record = records.record(forOutput: handedFile) {
                restore(record)
                return
            }
            var selection: Selection
            if let handedFile {
                selection = try await CaptureOne.selection(selecting: handedFile)
            } else {
                selection = try await CaptureOne.selection()
            }
            if handedFile == nil, let record = records.record(forOutput: selection.imagePath) {
                restore(record)
                return
            }
            var source = requested ?? ImageSource.preferred(in: defaults)
            var note: String?
            if source == .raw && !ImageSource.isRaw(selection.imagePath) {
                source = .captureOneEdit
                note = "\(selection.imagePath.lastPathComponent) is not a raw file, so it opens from its Capture One edit."
            }
            closeImage()
            let workFolder = CaptureOne.newExportFolder()
            let input: URL
            switch source {
            case .raw:
                try FileManager.default.createDirectory(at: workFolder, withIntermediateDirectories: true)
                input = selection.imagePath
            case .captureOneEdit:
                status = "Exporting from Capture One"
                input = try await CaptureOne.exportFull(to: workFolder)
            }
            do {
                try await open(input: input, source: source, workFolder: workFolder, selection: selection)
            } catch is RawUnreadable {
                // Capture One reads every camera it supports; the helper's decoders may not, so open its edit instead.
                closeImage()
                try? FileManager.default.removeItem(at: workFolder)
                source = .captureOneEdit
                note = "\(selection.imagePath.lastPathComponent) can't be read as a raw here, so it opens from its Capture One edit."
                status = "Exporting from Capture One"
                let editFolder = CaptureOne.newExportFolder()
                try await open(input: try await CaptureOne.exportFull(to: editFolder), source: source,
                               workFolder: editFolder, selection: selection)
            }
            timings["Open (\(source.label.lowercased()), measure, first preview)"] = ContinuousClock.now - openStarted
            status = note ?? (source == .raw ? image?.whiteBalanceNote : "Edits made in Capture One after opening need Open again")
        } catch {
            status = nil
            errorMessage = error.localizedDescription
        }
    }

    /// The white balance match's result for the image opened into `workFolder`, ignored if another image is open now.
    func setWhiteBalance(_ balance: WhiteBalance?, note: String, original frame: CGImage, workFolder: URL) {
        guard image?.workFolder == workFolder else { return }
        image?.whiteBalance = balance
        image?.whiteBalanceNote = note
        original = frame
        previewCache.clear()
    }

    /// The handed TIFF as Apply left it, so the next Apply knows the host has not changed it since.
    func noteWritten(_ revision: HandedTIFF.Revision, preFilm: URL) {
        image?.handedTIFF?.revision = revision
        image?.handedTIFF?.preFilm = preFilm
    }

    /// The user agreed to replace a re-edited file that changed since Grain Bridge wrote it.
    func acceptHandedChanges() {
        image?.handedTIFF?.changedSinceWritten = false
    }

    /// Forgets the open image and deletes its work folder (never the source raw).
    func closeImage() {
        if let previous = image { try? FileManager.default.removeItem(at: previous.workFolder) }
        image = nil
        thumbnails = [:]
        thumbnailKey = nil
        hideLoupe()
        exportPixels = nil
    }

    /// Opens a raw or an exported TIFF: locks the EV, renders the original and the first preview.
    func open(input: URL, source: ImageSource, workFolder: URL, selection: Selection, handed: HandedTIFF? = nil) async throws {
        guard let engine, let catalog else { throw EngineError(message: "The image engine is not running") }
        look = try look.validated(in: catalog)
        status = "Measuring exposure"
        // Capture One exports the white balance reference while the helper decodes the raw.
        let reference = source == .raw ? startWhiteBalanceReference(in: workFolder) : nil
        // A raw's first original is its neutral development: the white balance match measures it (WhiteBalanceMatch.swift).
        let reply: JSONValue
        do {
            (_, reply) = try await engine.request(originalCommand(input: input, whiteBalance: source == .raw ? .neutral : nil,
                                                                  handed: handed))
        } catch let error as EngineError where source == .raw {
            reference?.export.cancel()
            throw RawUnreadable(message: error.message)
        }
        original = try loadFrame(reply)
        settledPreviewLook = nil
        previewWithoutGrain = nil
        previewCache.clear()
        let previewLongEdge = Double(max(reply["width"].int, reply["height"].int))
        // The reply is the capped preview frame; the file's header has the full size.
        let size = displaySize(of: input) ?? (reply["width"].int, reply["height"].int)
        image = OpenImage(selection: selection, source: source, input: input, workFolder: workFolder,
                          name: selection.variantName.isEmpty ? input.deletingPathExtension().lastPathComponent : selection.variantName,
                          width: size.width, height: size.height, previewLongEdge: previewLongEdge, handedTIFF: handed)
        if source == .raw, let neutral = original { await matchWhiteBalance(neutral: neutral, reference: reference) }
        try await lockExposure()
        history = LookHistory(start: look)
        await renderPreview()
        await renderGrainFreePreview()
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
        // A batch sets the look per item and puts it back; those are not steps to undo.
        if !isDragging, !isBatchRunning { history.record(look) }
        do { try await lockExposure() } catch { errorMessage = error.localizedDescription; return }
        if look.withoutStrength != settledPreviewLook {
            await renderPreview(isDragging: isDragging)
        } else {
            // Back to the look on screen: a render still running for another look must not replace it.
            previewGeneration += 1
        }
        updateDisplayedPreview(isDragging: isDragging)
        if !isDragging {
            updateBlendedThumbnails()
            await renderGrainFreePreview()
            await renderThumbnails()
        }
    }

    func setZoom(_ level: Double) async {
        guard level != zoom else { return }
        zoom = level
        await renderPreview()
        await renderGrainFreePreview()
    }

    /// Measures the locked EV once per image and metering with upstream's own metering in the engine (Phase 0e).
    /// The one place to change if the EV should come from somewhere else.
    func lockExposure(for measured: Look? = nil) async throws {
        let target = measured ?? look
        guard let current = image, current.lockedEV[target.metering] == nil, let engine else { return }
        let command = meteringCommand(look: target, image: current)
        let (_, reply) = try await engine.request(command)
        try? FileManager.default.removeItem(atPath: command["preview_path"]?.string ?? "")
        image?.lockedEV[target.metering] = reply["film_histogram.ev"].double
    }

    /// The render that meters `look` on `image`: upstream's in-pipeline auto exposure on a draft-size frame.
    func meteringCommand(look: Look, image: OpenImage) -> [String: JSONValue] {
        var command = renderCommand(look: look, image: image, outputSpace: "sRGB")
        let overrides = look.meteringOverrides().merging(image.helperOverrides) { $1 }
        command["params"] = Look.params(defaults: catalog!.defaults, overrides: overrides)
        command["interactive_scale"] = .number(Self.dragLongEdge / image.previewLongEdge)
        return command
    }

    private func renderPreview(isDragging: Bool = false) async {
        guard let current = image, let engine, current.lockedEV[look.metering] != nil else { return }
        previewGeneration += 1
        let generation = previewGeneration
        isRendering = true
        defer { isRendering = false }
        var command = renderCommand(look: look, image: current, outputSpace: "sRGB")
        // The look may change while this renders; only the one sent counts as on screen.
        let rendered = look.withoutStrength
        let cacheKey = PreviewCache.Key(look: rendered, zoom: zoom, lockedEV: current.lockedEV[look.metering] ?? 0)
        if !isDragging, let cached = previewCache.frame(for: cacheKey) {
            preview = cached
            settledPreviewLook = rendered
            updateDisplayedPreview()
            await renderLoupe()
            return
        }
        let target = isDragging ? Self.dragLongEdge : Self.settledLongEdge * zoom
        if target < current.previewLongEdge { command["interactive_scale"] = .number(target / current.previewLongEdge) }
        do {
            let started = ContinuousClock.now
            guard let (_, reply) = try await engine.latestRequest(command) else { return }
            timings[isDragging ? "Preview while dragging" : "Preview settled"] = ContinuousClock.now - started
            let frame = try loadFrame(reply, path: command["preview_path"]!.string)
            if !isDragging { previewCache.store(frame, for: cacheKey) }
            guard generation == previewGeneration else { return }
            preview = frame
            settledPreviewLook = isDragging ? nil : rendered
            updateDisplayedPreview()
            backend = reply["backend"].string
            // A render that works again (say after the engine restarted) clears the last error.
            errorMessage = nil
        } catch { errorMessage = error.localizedDescription }
        await renderLoupe()
    }

    /// Previews, loupe crops and Apply always render at the image's locked EV for the look's metering.
    /// A loupe crop scales the film format by its share of the frame, so grain keeps its size.
    func renderCommand(look: Look, image: OpenImage, outputSpace: String, loupe: Loupe? = nil) -> [String: JSONValue] {
        let cropFraction = image.cropFraction * (loupe?.fraction ?? 1)
        let overrides = look.overrides(lockedEV: image.lockedEV[look.metering] ?? 0, cropFraction: cropFraction, outputSpace: outputSpace,
                                      film: catalog!.stock(look.film))
            .merging(image.helperOverrides) { $1 }
        let input = loupe?.crop ?? image.input
        return ["command": .string("render"), "input": .string(input.path), "film": .string(look.film),
                "paper": .string(look.helperPaper(in: catalog!)),
                "params": Look.params(defaults: catalog!.defaults, overrides: overrides),
                "limit_preview": .bool(true), "preview_path": .string(nextFramePath())]
    }

    /// The unrendered image (no film) at EV 0, with the raw's white balance when one is given.
    func originalCommand(input: URL, whiteBalance: WhiteBalance? = nil, handed: HandedTIFF? = nil) -> [String: JSONValue] {
        var overrides = look.overrides(lockedEV: 0, cropFraction: 1, outputSpace: "sRGB", film: nil)
        if let whiteBalance { overrides["io.raw_white_balance"] = whiteBalance.param }
        if let handed { overrides.merge(handed.helperOverrides) { $1 } }
        return ["command": .string("original"), "input": .string(input.path),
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
