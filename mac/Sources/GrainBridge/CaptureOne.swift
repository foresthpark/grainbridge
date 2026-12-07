// Port of app/src-tauri/src/c1.rs. Runs the scripts in applescript/ through osascript. The originals are in commit ebfb0c9.
import AppKit
import CoreGraphics
import Foundation

/// What Capture One reports about the selected variant.
struct Selection: Equatable {
    let documentName: String
    let isSession: Bool
    let capturesFolder: URL?
    let imagePath: URL
    let variantName: String
    /// Crop long edge divided by uncropped long edge. Grain and halation are sized from this (HANDOFF 6f).
    let cropFraction: Double
    /// The crop as fractions of the uncropped image, from the top left; nil when Capture One did not report it.
    var cropRect: CGRect? = nil
}

/// One of several selected variants, for batch apply.
struct SelectedVariant: Equatable, Identifiable {
    let id: String
    let name: String
    /// Uncropped pixel count, for the disk space estimate.
    let pixels: Int
}

enum CaptureOne {
    static let fullRecipe = "spektrafilm full"
    /// 2000 px on the long edge, same 16-bit ProPhoto Linear Response export: the white balance match's reference.
    static let proxyRecipe = "spektrafilm proxy"
    static let exportTimeout: Duration = .seconds(120)
    static let pollInterval: Duration = .milliseconds(250)

    /// The scripts ship in the bundle's Resources; GRAINBRIDGE_APPLESCRIPT overrides it for tests.
    static var scriptFolder: URL {
        ProcessInfo.processInfo.environment["GRAINBRIDGE_APPLESCRIPT"].map(URL.init(fileURLWithPath:))
            ?? Bundle.main.resourceURL!.appendingPathComponent("applescript")
    }

    static func selection() async throws -> Selection {
        try parseSelection(try await runScript("get_context"))
    }

    /// Keep the selected variant if it matches Open With, otherwise select the handed-over image.
    static func selection(selecting path: URL) async throws -> Selection {
        try parseSelection(try await runScript("get_context", [path.path, "select"]))
    }

    /// The image at `path` (its first variant) described as if it were the selection; the selection is not changed.
    static func selection(ofImageAt path: URL) async throws -> Selection {
        try parseSelection(try await runScript("get_context", [path.path]))
    }

    static func parseSelection(_ report: String) throws -> Selection {
        func field(_ key: String) -> String? {
            report.split(separator: "\n").lazy
                .compactMap { line -> String? in
                    let trimmed = line.trimmingCharacters(in: .whitespaces)
                    return trimmed.hasPrefix("\(key): ") ? String(trimmed.dropFirst(key.count + 2)) : nil
                }
                .first
        }
        func longEdge(_ value: String?) -> Double? {
            let sides = value?.split(separator: "x").compactMap { Double($0) } ?? []
            return sides.count == 2 ? sides.max() : nil
        }
        if field("no_document") == "true" { throw EngineError(message: "Open a session or catalog in Capture One") }
        guard field("selected_count") == "1" else { throw EngineError(message: "Select exactly one image in Capture One") }
        guard let imagePath = field("image_path") else { throw EngineError(message: "Capture One did not report the image path") }
        // image_dimensions can be one pixel off the export size (6719 vs 6720), so cap at 1.
        var cropFraction = 1.0
        if let crop = longEdge(field("crop_size")), let full = longEdge(field("image_dimensions")), full > 0 {
            cropFraction = min(crop / full, 1)
        }
        return Selection(documentName: field("document_name") ?? "",
                         isSession: field("document_kind") == "session",
                         capturesFolder: field("captures_folder").map { URL(fileURLWithPath: $0, isDirectory: true) },
                         imagePath: URL(fileURLWithPath: imagePath),
                         variantName: field("variant") ?? "",
                         cropFraction: cropFraction,
                         cropRect: cropRect(field("crop"), image: field("image_dimensions")))
    }

    /// Capture One's crop {centerX, centerY, width, height} in pixels with a bottom-left origin, as fractions of
    /// the image from the top left. UNVERIFIED for rotated (portrait) raws: checked live in step 3.
    static func cropRect(_ crop: String?, image: String?) -> CGRect? {
        let values = crop?.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) } ?? []
        let size = image?.split(separator: "x").compactMap { Double($0) } ?? []
        guard values.count == 4, size.count == 2, size[0] > 0, size[1] > 0 else { return nil }
        let (centerX, centerY, width, height) = (values[0], values[1], values[2], values[3])
        let rect = CGRect(x: (centerX - width / 2) / size[0], y: 1 - (centerY + height / 2) / size[1],
                          width: width / size[0], height: height / size[1])
        return rect.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
    }

    static func selectedVariants() async throws -> [SelectedVariant] {
        try parseSelectedVariants(try await runScript("get_context"))
    }

    static func parseSelectedVariants(_ report: String) throws -> [SelectedVariant] {
        var variants: [SelectedVariant] = []
        var name = "", id = "", pixels = 0
        func flush() { if !id.isEmpty { variants.append(SelectedVariant(id: id, name: name, pixels: pixels)) } }
        for line in report.split(separator: "\n").map({ $0.trimmingCharacters(in: .whitespaces) }) {
            if line == "no_document: true" { throw EngineError(message: "Open a session or catalog in Capture One") }
            if line.hasPrefix("variant: ") { flush(); name = String(line.dropFirst(9)); id = ""; pixels = 0 }
            if line.hasPrefix("variant_id: ") { id = String(line.dropFirst(12)) }
            if line.hasPrefix("image_dimensions: ") {
                pixels = line.dropFirst(18).split(separator: "x").compactMap { Int($0) }.reduce(1, *)
            }
        }
        flush()
        guard !variants.isEmpty else { throw EngineError(message: "Select one or more images in Capture One") }
        return variants
    }

    /// Makes exactly these variants the selection in the current collection.
    static func select(_ ids: [String]) async throws {
        let result = try await runScript("select_variants", ids)
        guard result == "ok" else { throw EngineError(message: "Capture One could not select the image:\(result.dropFirst(6))") }
    }

    /// Exports the selected variant at full resolution through a Linear Response clone into `folder`,
    /// which must be new and empty: the first finished `.tif` in it is taken as the export.
    static func exportFull(to folder: URL) async throws -> URL {
        try await export(recipe: fullRecipe, to: folder)
    }

    /// The same export through `recipe` (full or proxy).
    static func export(recipe: String, to folder: URL) async throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let recipes = try await runScript("ensure_recipes", recipe == fullRecipe ? [folder.path, "full"] : [folder.path])
        guard recipes == "ok" else { throw EngineError(message: "Capture One recipe settings did not apply:\n\(recipes)") }
        let job = try await runScript("export_selected", [recipe])
        if job.hasPrefix("ERROR:") {
            if job.contains("Invalid process output folder") {
                // Seen on a new catalog: its own output folder is an unset relative path, and Capture One
                // refuses to process even when the recipe has a custom location.
                throw EngineError(message: "Capture One has no valid output folder for this catalog. Open the Process tab, set an Output Location for the catalog, then try again.")
            }
            throw EngineError(message: "Capture One could not export the image:\(job.dropFirst(6))")
        }
        let ids = job.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        let exported = await Result(catching: { try await waitForTIFF(in: folder) })
        // The clone only exists for this export. Delete it even if the export failed.
        if ids.count >= 4 { _ = try? await runScript("delete_variant", Array(ids[1...3])) }
        return try exported.get()
    }

    /// Puts the rendered TIFF where Capture One shows it, as `<stem>_sf_<film>.tif`. Never overwrites a file.
    /// Sessions: saved in the session's Capture folder, then Capture One is made to index it.
    /// Catalogs: stage in ~/Pictures/Grain Bridge and import; Capture One copies it into the library
    /// by the catalog's import settings (next to the source, by date, on the throwaway catalog).
    static func placeResult(_ rendered: URL, for selection: Selection, film: String) async throws -> URL {
        let fm = FileManager.default
        let folder = selection.isSession ? (selection.capturesFolder ?? stagingFolder) : stagingFolder
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let target = freeName(in: folder, base: "\(selection.imagePath.deletingPathExtension().lastPathComponent)_sf_\(film)")
        // Copy under a temporary name first so Capture One never sees a half-written file.
        let partial = stagingFile(beside: target)
        do { try fm.copyItem(at: rendered, to: partial) }
        catch { throw EngineError(message: "Cannot save the result to \(folder.path): \(error.localizedDescription)") }
        do { try fm.moveItem(at: partial, to: target) }
        catch { try? fm.removeItem(at: partial); throw error }
        if selection.isSession {
            // Capture One does not always notice files added from outside, so make it look (2026-11-27).
            let shown = try await runScript("show_in_session", [target.path])
            if shown != "ok" { throw EngineError(message: "Saved \(target.lastPathComponent) in \(folder.path), but Capture One has not listed it yet. Open that folder in Capture One to see it.") }
            return target
        }

        let imported = try await runScript("import_file", [target.path])
        // UNKNOWN: Capture One has not shown it yet; keep the staged file, it may be referenced in place.
        if imported == "UNKNOWN" { return target }
        let importedURL = URL(fileURLWithPath: imported)
        // Capture One made its own copy in the library, so the staged one is redundant.
        if importedURL.standardizedFileURL != target.standardizedFileURL { try? fm.removeItem(at: target) }
        return importedURL
    }

    /// Puts `rect` (fractions of the frame, top-left origin) on the image at `path` as its Capture One crop.
    /// Collects a result in the document's "Grain Bridge" album, made if missing. Cosmetic: a failure is ignored.
    static func addToAlbum(_ path: URL) async {
        _ = try? await runScript("add_to_album", [path.path])
    }

    static func setCrop(_ rect: CGRect, on path: URL) async throws {
        let result = try await runScript("set_crop", [path.path] + [rect.minX, rect.minY, rect.width, rect.height].map { String(Double($0)) })
        guard result == "ok" else { throw EngineError(message: "Capture One could not crop \(path.lastPathComponent):\(result.dropFirst(6))") }
    }

    /// Capture One refuses temporary folders (/private/tmp, /var/folders) as a recipe location and quietly
    /// keeps its own, so exports go under the app's Caches folder, one new subfolder per export.
    static var exportsFolder: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("studio.doubletree.grainbridge/exports", isDirectory: true)
    }

    static func newExportFolder() -> URL {
        exportsFolder.appendingPathComponent(UUID().uuidString, isDirectory: true)
    }

    static var stagingFolder: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures/Grain Bridge", isDirectory: true)
    }

    static func freeName(in folder: URL, base: String) -> URL {
        let first = folder.appendingPathComponent("\(base).tif")
        if !FileManager.default.fileExists(atPath: first.path) { return first }
        return (2...).lazy.map { folder.appendingPathComponent("\(base)_\($0).tif") }
            .first { !FileManager.default.fileExists(atPath: $0.path) }!
    }

    /// Any Capture One version: the bundle id carries the major version (com.captureone.captureone16).
    static var isRunning: Bool {
        NSWorkspace.shared.runningApplications.contains { app in
            let id = app.bundleIdentifier ?? ""
            return id.hasPrefix("com.captureone.") || id.hasPrefix("com.phaseone.")
        }
    }

    /// Capture One writes `name.tif.tmp` and renames it when done, so only a finished `.tif` counts.
    private static func waitForTIFF(in folder: URL) async throws -> URL {
        let deadline = ContinuousClock.now + exportTimeout
        while ContinuousClock.now < deadline {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            if let name = names.first(where: { $0.hasSuffix(".tif") }) { return folder.appendingPathComponent(name) }
            guard isRunning else { throw EngineError(message: "Capture One quit during the export. Open it, select the image, then try again.") }
            try await Task.sleep(for: pollInterval)
        }
        throw EngineError(message: "Capture One did not finish the export in time")
    }

    /// Runs one script off the main thread. osascript's stderr carries harmless CFURL warnings,
    /// so it only matters when the exit code is non-zero (Phase 0f).
    /// A script still running after this is stopped: a stuck Apple event would otherwise hang Apply or Open forever.
    static let scriptTimeout: TimeInterval = 120

    static func runScript(_ name: String, _ arguments: [String] = []) async throws -> String {
        // `tell application` would launch Capture One, so a closed Capture One is reported instead.
        guard isRunning else { throw EngineError(message: "Capture One is not running. Open it, select an image, then try again.") }
        let script = scriptFolder.appendingPathComponent("\(name).applescript")
        return try await Task.detached {
            let process = Process(), output = Pipe(), errors = Pipe()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = [script.path] + arguments
            process.standardOutput = output
            process.standardError = errors
            try process.run()
            let stopIfStuck = DispatchWorkItem { if process.isRunning { process.terminate() } }
            DispatchQueue.global().asyncAfter(deadline: .now() + scriptTimeout, execute: stopIfStuck)
            let stdout = output.fileHandleForReading.readDataToEndOfFile()
            let stderr = errors.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            stopIfStuck.cancel()
            if process.terminationReason == .uncaughtSignal {
                throw EngineError(message: "Capture One did not answer script \(name) within \(Int(scriptTimeout)) seconds.")
            }
            guard process.terminationStatus == 0 else {
                let message = String(decoding: stderr, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                if message.contains("-1743") || message.contains("not allowed") {
                    throw EngineError(message: "Allow Grain Bridge to control Capture One in System Settings > Privacy & Security > Automation")
                }
                throw EngineError(message: "Capture One script \(name) failed: \(message)")
            }
            return String(decoding: stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        }.value
    }
}

private extension Result where Failure == Error {
    init(catching body: () async throws -> Success) async {
        do { self = .success(try await body()) } catch { self = .failure(error) }
    }
}
