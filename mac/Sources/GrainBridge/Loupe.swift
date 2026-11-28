// The grain loupe: a 100% region of the image, rendered with the image's own grain size.
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The helper always develops the whole frame (it ignores `io.crop`), so the loupe works one of two ways:
/// - Capture One edit: a crop cut from the export, rendered with the film format scaled by the crop's share of
///   the frame so grain keeps its size. Checked 2026-11-26 on the Canon parity input: without grain a crop matches
///   the same region of a full render exactly; with grain its RMS matches (0.0177 both). Within about 40 px of the
///   crop's edge, halation sees fewer neighbours than in the full frame.
/// - Raw: a raw cannot be cut, so the loupe is the region of a full-resolution render: exact, edges included. The
///   helper caps that frame at 8192 px on the long edge, so on larger sensors the loupe is slightly under 100%.
struct Loupe {
    static let side = 640

    let id = UUID()
    /// The crop the helper renders (Capture One edit only). Ours, in the scratch folder, deleted with the loupe.
    let crop: URL?
    /// Where the loupe was put, 0...1 from the top left.
    let center: CGPoint
    /// The region shown: in image pixels for a crop, in full-render frame pixels for a raw.
    var rect: CGRect
    /// The crop's long edge over the image's, which scales the film format (1 for a raw).
    let fraction: Double
    var film: CGImage?
    /// The region at EV 0. Views apply the locked EV, as for the full original.
    var original: CGImage?

    /// A `side`-pixel square around `center`, kept inside a `width` × `height` frame.
    static func region(around center: CGPoint, width: Int, height: Int) -> CGRect {
        let regionWidth = min(side, width), regionHeight = min(side, height)
        let x = min(max(Int(center.x * Double(width)) - regionWidth / 2, 0), width - regionWidth)
        let y = min(max(Int(center.y * Double(height)) - regionHeight / 2, 0), height - regionHeight)
        return CGRect(x: x, y: y, width: regionWidth, height: regionHeight)
    }

    /// Cuts the region around `center` and writes it as an uncompressed TIFF with the export's bit depth and profile.
    static func cut(_ source: CGImage, around center: CGPoint, to url: URL) throws -> CGRect {
        let rect = region(around: center, width: source.width, height: source.height)
        let options = [kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFCompression: 1]] as CFDictionary
        guard let crop = source.cropping(to: rect),
              let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.tiff.identifier as CFString, 1, nil)
        else { throw EngineError(message: "Could not cut the loupe crop") }
        CGImageDestinationAddImage(destination, crop, options)
        guard CGImageDestinationFinalize(destination) else { throw EngineError(message: "Could not write the loupe crop") }
        return rect
    }

    /// Decodes the whole export once; cropping then needs no further reads.
    static func decode(_ export: URL) throws -> CGImage {
        let options = [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(export as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, options)
        else { throw EngineError(message: "Could not read the exported image for the loupe") }
        return image
    }
}

extension BridgeModel {
    /// Shows the loupe around `center` (0...1 from the top left), then renders it and its original.
    func showLoupe(at center: CGPoint) async {
        guard let current = image, let engine else { return }
        do {
            if current.source == .raw {
                hideLoupe()
                let shown = Loupe(crop: nil, center: center, rect: .zero, fraction: 1)
                loupe = shown
                var command = originalCommand(input: current.input, whiteBalance: current.whiteBalance)
                command["limit_preview"] = .bool(false)
                let (_, reply) = try await engine.request(command)
                let full = try loadFrame(reply, path: command["preview_path"]!.string)
                let rect = Loupe.region(around: center, width: full.width, height: full.height)
                if loupe?.id == shown.id {
                    loupe?.rect = rect
                    loupe?.original = full.cropping(to: rect)
                }
                await renderLoupe()
                return
            }
            // ponytail: holds the decoded export (about 360 MB at 60 MP) until the next Open; decode per crop if memory bites.
            let pixels: CGImage
            if let exportPixels { pixels = exportPixels } else {
                pixels = try await Task.detached { try Loupe.decode(current.input) }.value
                exportPixels = pixels
            }
            let crop = scratch.appendingPathComponent("loupe-\(UUID().uuidString).tif")
            let rect = try await Task.detached { try Loupe.cut(pixels, around: center, to: crop) }.value
            guard image?.input == current.input else { try? FileManager.default.removeItem(at: crop); return }
            let longEdge = Double(max(current.width, current.height))
            hideLoupe()
            let shown = Loupe(crop: crop, center: center, rect: rect, fraction: Double(max(rect.width, rect.height)) / longEdge)
            loupe = shown
            let command = originalCommand(input: crop)
            let (_, reply) = try await engine.request(command)
            let original = try loadFrame(reply, path: command["preview_path"]!.string)
            if loupe?.id == shown.id { loupe?.original = original }
            await renderLoupe()
        } catch { errorMessage = error.localizedDescription }
    }

    func hideLoupe() {
        if let crop = loupe?.crop { try? FileManager.default.removeItem(at: crop) }
        loupe = nil
    }

    /// The loupe render of `look`: the crop for a Capture One edit, the full frame for a raw.
    private func loupeCommand(look: Look, image: OpenImage, loupe: Loupe) -> [String: JSONValue] {
        guard loupe.crop == nil else { return renderCommand(look: look, image: image, outputSpace: "sRGB", loupe: loupe) }
        var command = renderCommand(look: look, image: image, outputSpace: "sRGB")
        command["limit_preview"] = .bool(false)
        return command
    }

    /// The loupe's pixels from a loupe render: the whole crop, or the region of a raw's full frame.
    private func loupeRegion(_ frame: CGImage, loupe: Loupe) -> CGImage? {
        guard loupe.crop == nil else { return frame }
        return frame.cropping(to: Loupe.region(around: loupe.center, width: frame.width, height: frame.height))
    }

    /// Renders the loupe with the current look. Runs after every preview.
    func renderLoupe() async {
        guard let current = image, let engine, let shown = loupe, current.lockedEV[look.metering] != nil else { return }
        let command = loupeCommand(look: look, image: current, loupe: shown)
        do {
            guard let (_, reply) = try await engine.latestRequest(command, slot: "loupe") else { return }
            let frame = try loadFrame(reply, path: command["preview_path"]!.string)
            if loupe?.id == shown.id { loupe?.film = loupeRegion(frame, loupe: shown) }
        } catch { errorMessage = error.localizedDescription }
        await renderSnapshotLoupes()
    }

    /// The loupe region in every pinned look, for the compare grid. Same region, same 100% scale.
    func renderSnapshotLoupes() async {
        guard let engine, let shown = loupe else { return }
        for snapshot in snapshots {
            guard loupe?.id == shown.id, let current = image else { return }
            do {
                try await lockExposure(for: snapshot.look)
                let command = loupeCommand(look: snapshot.look, image: current, loupe: shown)
                guard let (_, reply) = try await engine.latestRequest(command, slot: "loupe-\(snapshot.id)") else { continue }
                let frame = try loadFrame(reply, path: command["preview_path"]!.string)
                if loupe?.id == shown.id, let index = snapshots.firstIndex(where: { $0.id == snapshot.id }) {
                    snapshots[index].loupeFrame = loupeRegion(frame, loupe: shown)
                }
            } catch { errorMessage = error.localizedDescription; return }
        }
    }
}
