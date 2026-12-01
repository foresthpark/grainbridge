// Help > Copy diagnostics (IMPLEMENTATION Step 17): versions, setup and timings. No images, paths or file names.
import AppKit
import Foundation
import ImageIO

extension BridgeModel {
    func diagnostics(captureOne: String?) -> String {
        let app = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        let memory = ProcessInfo.processInfo.physicalMemory / 1_073_741_824
        var lines = [
            "Grain Bridge \(app), engine \(RenderRecords.currentEngine)",
            "macOS \(ProcessInfo.processInfo.operatingSystemVersionString), \(Self.macModel), \(memory) GB",
            "Capture One: \(captureOne ?? "not running")",
            "Render backend: \(backend ?? "not used yet")",
        ]
        if let image {
            lines.append("Open image: \(image.width)×\(image.height), crop fraction \(String(format: "%.2f", image.selection.cropFraction))")
            if let handed = image.handedTIFF {
                lines.append("Opened from a host's Edit With or Edit In: \(handed.bitDepth)-bit \(handed.colorSpace), \(handed.isWritable ? "writable" : "view only")")
            } else {
                lines.append("Opened from the Capture One selection in a \(image.selection.isSession ? "session" : "catalog"), developed from \(image.source.label.lowercased())")
            }
            // Camera make and model are image metadata: shown in the copied text, where the user can remove them.
            if image.source == .raw, let camera = Self.camera(of: image.input) { lines.append("Camera: \(camera)") }
        }
        lines.append(contentsOf: timings.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value.formatted(.units(allowed: [.seconds, .milliseconds], width: .narrow)))" })
        if let errorMessage { lines.append("Last error: \(Self.scrubbed(errorMessage, known: knownNames))") }
        return lines.joined(separator: "\n")
    }

    /// Copies the diagnostics for a bug report. Asks Capture One only for its version, and only if it is running.
    func copyDiagnostics() async {
        var version: String?
        if CaptureOne.isRunning, let report = try? await CaptureOne.runScript("get_context") {
            version = report.split(separator: "\n").first { $0.hasPrefix("app_version: ") }.map { String($0.dropFirst(13)) }
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(diagnostics(captureOne: version), forType: .string)
        status = "Diagnostics copied. They hold versions, setup and timings, with no file names or paths."
    }

    /// The open image's names, which error messages quote without a path.
    private var knownNames: [String] {
        guard let image else { return [] }
        let files = [image.selection.imagePath, image.input]
        return files.flatMap { [$0.lastPathComponent, $0.deletingPathExtension().lastPathComponent] }
            + [image.selection.variantName, image.name]
    }

    /// `text` without file paths or file names: paths (which can contain spaces) run to the end of the sentence,
    /// names are the open image's own and any word with an image file extension.
    static func scrubbed(_ text: String, known: [String]) -> String {
        var result = text
        for name in known.filter({ !$0.isEmpty }).sorted(by: { $0.count > $1.count }) {
            result = result.replacingOccurrences(of: name, with: "<name>")
        }
        result = result.replacingOccurrences(of: #"(?m)(?<=^|\s)[~/][^\n]*?(?=[.,:;](\s|$)|$)"#, with: "<path>",
                                             options: .regularExpression)
        return result.replacingOccurrences(of: #"\S+\.(?i:tiff?|jpe?g|heic|png|psd|dng|cr[23w]|nef|arw|raf|orf|rw2|pef|srw|3fr|iiq|x3f|rwl|erf)\b"#,
                                           with: "<name>", options: .regularExpression)
    }

    /// For example "Mac14,2".
    static var macModel: String {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        var model = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("hw.model", &model, &size, nil, 0)
        return String(cString: model)
    }

    static func camera(of raw: URL) -> String? {
        guard let source = CGImageSourceCreateWithURL(raw as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] else { return nil }
        let parts = [tiff[kCGImagePropertyTIFFMake], tiff[kCGImagePropertyTIFFModel]].compactMap { $0 as? String }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }
}
