// Help > Copy diagnostics (IMPLEMENTATION Step 17): versions and timings only. No images, paths or names.
import AppKit
import Foundation

extension BridgeModel {
    func diagnostics(captureOne: String?) -> String {
        let app = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        var lines = [
            "Grain Bridge \(app), engine \(RenderRecords.currentEngine)",
            "macOS \(ProcessInfo.processInfo.operatingSystemVersionString)",
            "Capture One: \(captureOne ?? "not running")",
            "Render backend: \(backend ?? "not used yet")",
        ]
        if let image { lines.append("Open image: \(image.width)×\(image.height), crop fraction \(String(format: "%.2f", image.selection.cropFraction))") }
        lines.append(contentsOf: timings.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value.formatted(.units(allowed: [.seconds, .milliseconds], width: .narrow)))" })
        if let errorMessage { lines.append("Last error: \(errorMessage)") }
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
        status = "Diagnostics copied. They hold versions and timings only."
    }
}
