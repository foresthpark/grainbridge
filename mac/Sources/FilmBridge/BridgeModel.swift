// The open, preview and apply flows, ported from app/src-tauri/src/lib.rs and app/src/App.tsx.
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
    /// The unrendered image at EV 0. Views show it with `originalEV` applied, as Python's prophoto_to_srgb did.
    private(set) var original: CGImage?
    private(set) var isOpening = false
    private(set) var isRendering = false
    private(set) var isApplying = false
    /// Capture One is importing an applied result. Previews keep working; Open and Apply wait for it.
    private(set) var isPlacing = false
    private(set) var status: String?
    private(set) var errorMessage: String?
    private(set) var backend: String?

    private var engine: EngineClient?
    private let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("film-bridge-\(UUID().uuidString)")
    private var frameCounter = 0

    var originalEV: Double { image.flatMap { $0.lockedEV[look.metering] } ?? 0 }

    /// Starts the engine and clears exports left by a crash.
    func start() async {
        try? FileManager.default.removeItem(at: CaptureOne.exportsFolder)
        do {
            try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
            let engine = EngineClient(paths: try EnginePaths.locate())
            self.engine = engine
            catalog = Catalog(try await engine.catalog())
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
        do {
            status = "Exporting from Capture One"
            let selection = try await CaptureOne.selection()
            if let previous = image { try? FileManager.default.removeItem(at: previous.export.deletingLastPathComponent()) }
            image = nil
            let export = try await CaptureOne.exportFull(to: CaptureOne.newExportFolder())
            try await open(export: export, selection: selection)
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
    }

    /// Call after any change to `look`. `isDragging` renders a smaller frame; call again with false when it settles.
    func lookChanged(isDragging: Bool = false) async {
        guard image != nil, let catalog else { return }
        do {
            look = try look.validated(in: catalog)
            try await lockExposure()
        } catch { errorMessage = error.localizedDescription; return }
        await renderPreview(isDragging: isDragging)
    }

    /// Renders at full resolution, saves 16-bit ProPhoto and adds the result to Capture One.
    func apply() async {
        guard let image, let engine, let catalog, !isApplying, !isPlacing else { return }
        isApplying = true
        errorMessage = nil
        defer { isApplying = false }
        do {
            // Placing uses whatever is selected in Capture One now, so make sure it is still the same image.
            let current = try await CaptureOne.selection()
            guard current.imagePath == image.selection.imagePath else {
                throw EngineError(message: "The selection in Capture One changed. Select \(image.selection.imagePath.lastPathComponent) again.")
            }
            let look = try look.validated(in: catalog)
            status = "Rendering at full resolution"
            let rendered = image.export.deletingLastPathComponent().appendingPathComponent("result-\(UUID().uuidString).tif")
            let render = try applyRenderCommand(look: look, image: image)
            let saveOptions: JSONValue = .object(["bit_depth": .number(16), "color_space": .string("ProPhoto RGB"),
                                                  "copy_metadata": .bool(true), "jpeg_quality": .number(95)])
            _ = try await engine.renderThenSave(render: render, save: ["output": .string(rendered.path), "save_options": saveOptions])
            // A catalog import takes Capture One about 12 s for 40 MP (2026-11-25 timings), so it runs on its own.
            isPlacing = true
            status = "Adding the result to Capture One"
            Task { await place(rendered, for: current, film: look.film) }
        } catch {
            status = nil
            errorMessage = error.localizedDescription
        }
    }

    private func place(_ rendered: URL, for selection: Selection, film: String) async {
        defer {
            try? FileManager.default.removeItem(at: rendered)
            isPlacing = false
        }
        do {
            let placed = try await CaptureOne.placeResult(rendered, for: selection, film: film)
            status = "Added \(placed.lastPathComponent) to Capture One"
        } catch {
            status = nil
            errorMessage = error.localizedDescription
        }
    }

    /// Measures the locked EV once per image and metering with upstream's own metering in the engine (Phase 0e).
    /// The one place to change if the EV should come from somewhere else.
    private func lockExposure() async throws {
        guard let current = image, current.lockedEV[look.metering] == nil, let engine, let catalog else { return }
        var command = renderCommand(look: look, image: current, outputSpace: "sRGB")
        command["params"] = Look.params(defaults: catalog.defaults, overrides: look.meteringOverrides())
        command["interactive_scale"] = .number(Self.dragLongEdge / current.previewLongEdge)
        let (_, reply) = try await engine.request(command)
        try? FileManager.default.removeItem(atPath: command["preview_path"]?.string ?? "")
        image?.lockedEV[look.metering] = reply["film_histogram.ev"].double
    }

    private func renderPreview(isDragging: Bool = false) async {
        guard let current = image, let engine, current.lockedEV[look.metering] != nil else { return }
        isRendering = true
        defer { isRendering = false }
        var command = renderCommand(look: look, image: current, outputSpace: "sRGB")
        let target = isDragging ? Self.dragLongEdge : Self.settledLongEdge
        if target < current.previewLongEdge { command["interactive_scale"] = .number(target / current.previewLongEdge) }
        do {
            guard let (_, reply) = try await engine.latestRequest(command) else { return }
            preview = try loadFrame(reply, path: command["preview_path"]!.string)
            backend = reply["backend"].string
        } catch { errorMessage = error.localizedDescription }
    }

    /// The full-resolution render behind Apply. It must use the same locked EV as the preview.
    func applyRenderCommand(look: Look, image: OpenImage) throws -> [String: JSONValue] {
        guard image.lockedEV[look.metering] != nil else { throw EngineError(message: "The exposure is not measured yet. Try again.") }
        var command = renderCommand(look: look, image: image, outputSpace: "ProPhoto RGB")
        command["limit_preview"] = .bool(false)
        return command
    }

    /// Previews and Apply always render at the image's locked EV for the look's metering.
    private func renderCommand(look: Look, image: OpenImage, outputSpace: String) -> [String: JSONValue] {
        let overrides = look.overrides(lockedEV: image.lockedEV[look.metering] ?? 0, cropFraction: image.selection.cropFraction, outputSpace: outputSpace)
        return ["command": .string("render"), "input": .string(image.export.path), "film": .string(look.film),
                "paper": .string(look.helperPaper(in: catalog!)),
                "params": Look.params(defaults: catalog!.defaults, overrides: overrides),
                "limit_preview": .bool(true), "preview_path": .string(nextFramePath())]
    }

    private func originalCommand(export: URL) -> [String: JSONValue] {
        let overrides = look.overrides(lockedEV: 0, cropFraction: 1, outputSpace: "sRGB")
        return ["command": .string("original"), "input": .string(export.path),
                "params": Look.params(defaults: catalog!.defaults, overrides: overrides),
                "limit_preview": .bool(true), "preview_path": .string(nextFramePath())]
    }

    /// A new file per frame, so a queued render never overwrites one still being read.
    private func nextFramePath() -> String {
        frameCounter += 1
        return scratch.appendingPathComponent("frame-\(frameCounter).rgba").path
    }

    private var lastFramePath: String { scratch.appendingPathComponent("frame-\(frameCounter).rgba").path }

    private func loadFrame(_ reply: JSONValue, path: String? = nil) throws -> CGImage {
        let path = path ?? lastFramePath
        defer { try? FileManager.default.removeItem(atPath: path) }
        return try Frame.image(rgba: Data(contentsOf: URL(fileURLWithPath: path)), width: reply["width"].int, height: reply["height"].int)
    }
}

/// The helper's preview buffers: raw 8-bit RGBA in sRGB, no header (Phase 0a).
enum Frame {
    static func image(rgba: Data, width: Int, height: Int) throws -> CGImage {
        guard width > 0, height > 0, rgba.count == width * height * 4,
              let provider = CGDataProvider(data: rgba as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { throw EngineError(message: "The image engine returned a frame of the wrong size") }
        return image
    }

    private static let context = CIContext()

    /// Brightens by `ev` stops in linear light (Core Image works linear), as Python's prophoto_to_srgb did.
    static func exposed(_ image: CGImage, ev: Double) -> CGImage {
        guard ev != 0 else { return image }
        let adjusted = CIImage(cgImage: image).applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: ev])
        return context.createCGImage(adjusted, from: adjusted.extent, format: .RGBA8,
                                     colorSpace: CGColorSpace(name: CGColorSpace.sRGB)) ?? image
    }
}
