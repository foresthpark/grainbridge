// The grain loupe: a 100% crop of the full-resolution export, rendered with the image's own grain size.
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The helper always develops the whole frame (it ignores `io.crop`), so the loupe renders a crop cut
/// from the export, with the film format scaled by the crop's share of the frame so grain keeps its size.
/// Checked 2026-11-26 on the Canon parity input: without grain a crop matches the same region of a full
/// render exactly; with grain its RMS matches (0.0177 both). Within about 40 px of the crop's edge,
/// halation sees fewer neighbours than in the full frame.
struct Loupe {
    static let side = 640

    /// The uncompressed crop the helper renders.
    let input: URL
    /// The crop in image pixels, from the top left.
    let rect: CGRect
    /// The crop's long edge over the image's, which scales the film format.
    let fraction: Double
    var film: CGImage?
    /// The crop at EV 0. Views apply the locked EV, as for the full original.
    var original: CGImage?

    /// Cuts a `side`-pixel square around `center` (0...1 from the top left), kept inside the image,
    /// and writes it as an uncompressed TIFF with the export's bit depth and profile.
    static func cut(_ source: CGImage, around center: CGPoint, to url: URL) throws -> CGRect {
        let width = min(side, source.width), height = min(side, source.height)
        let x = min(max(Int(center.x * Double(source.width)) - width / 2, 0), source.width - width)
        let y = min(max(Int(center.y * Double(source.height)) - height / 2, 0), source.height - height)
        let rect = CGRect(x: x, y: y, width: width, height: height)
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
    /// Shows the loupe around `center` (0...1 from the top left): cuts the crop, then renders it and its original.
    func showLoupe(at center: CGPoint) async {
        guard let current = image, let engine else { return }
        do {
            // ponytail: holds the decoded export (about 360 MB at 60 MP) until the next Open; decode per crop if memory bites.
            let pixels: CGImage
            if let exportPixels { pixels = exportPixels } else {
                pixels = try await Task.detached { try Loupe.decode(current.export) }.value
                exportPixels = pixels
            }
            let input = scratch.appendingPathComponent("loupe-\(UUID().uuidString).tif")
            let rect = try await Task.detached { try Loupe.cut(pixels, around: center, to: input) }.value
            guard image?.export == current.export else { try? FileManager.default.removeItem(at: input); return }
            let longEdge = Double(max(current.width, current.height))
            hideLoupe()
            loupe = Loupe(input: input, rect: rect, fraction: Double(max(rect.width, rect.height)) / longEdge)
            let command = originalCommand(export: input)
            let (_, reply) = try await engine.request(command)
            let original = try loadFrame(reply, path: command["preview_path"]!.string)
            if loupe?.input == input { loupe?.original = original }
            await renderLoupe()
        } catch { errorMessage = error.localizedDescription }
    }

    func hideLoupe() {
        if let input = loupe?.input { try? FileManager.default.removeItem(at: input) }
        loupe = nil
    }

    /// Renders the loupe crop with the current look. Runs after every preview.
    func renderLoupe() async {
        guard let current = image, let engine, let shown = loupe, current.lockedEV[look.metering] != nil else { return }
        let command = renderCommand(look: look, image: current, outputSpace: "sRGB", loupe: shown)
        do {
            guard let (_, reply) = try await engine.latestRequest(command, slot: "loupe") else { return }
            let film = try loadFrame(reply, path: command["preview_path"]!.string)
            if loupe?.input == shown.input { loupe?.film = film }
        } catch { errorMessage = error.localizedDescription }
        await renderSnapshotLoupes()
    }

    /// The loupe crop in every pinned look, for the compare grid. Same region, same 100% scale.
    func renderSnapshotLoupes() async {
        guard let engine, let shown = loupe else { return }
        for snapshot in snapshots {
            guard loupe?.input == shown.input, let current = image else { return }
            do {
                try await lockExposure(for: snapshot.look)
                let command = renderCommand(look: snapshot.look, image: current, outputSpace: "sRGB", loupe: shown)
                guard let (_, reply) = try await engine.latestRequest(command, slot: "loupe-\(snapshot.id)") else { continue }
                let frame = try loadFrame(reply, path: command["preview_path"]!.string)
                if loupe?.input == shown.input, let index = snapshots.firstIndex(where: { $0.id == snapshot.id }) {
                    snapshots[index].loupeFrame = frame
                }
            } catch { errorMessage = error.localizedDescription; return }
        }
    }
}
