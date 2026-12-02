// Preset and recent-look thumbnails (IMPLEMENTATION Step 28): each look rendered small on the open photo with the
// stock thumbnails' colour-only rules, after the stocks. Only looks not yet rendered for this key are rendered.
import CoreGraphics
import Foundation

extension BridgeModel {
    func renderLookThumbnails() async {
        guard let current = image, let catalog, let engine, let key = thumbnailKey else { return }
        let looks = presets.filter { presetProblem($0) == nil }.map(\.look) + recentLooks.valid(in: catalog)
        for ruled in Set(looks.map(\.thumbnailRuled)) where lookThumbnails[ruled] == nil {
            guard thumbnailKey == key, image?.input == current.input else { return }
            // A look metered another way is measured first, as a pinned snapshot is.
            try? await lockExposure(for: ruled)
            guard let current = image else { return }
            var command = renderCommand(look: ruled, image: current, outputSpace: "sRGB")
            command["command"] = .string("thumbnail")
            command["long_side"] = .number(Double(Self.thumbnailLongSide))
            command["limit_preview"] = nil
            // A missing thumbnail is cosmetic; the main preview reports real errors.
            guard let (_, reply) = try? await engine.request(command),
                  let frame = try? loadFrame(reply, path: command["preview_path"]!.string) else { continue }
            if thumbnailKey == key { lookThumbnails[ruled] = frame }
        }
    }
}
