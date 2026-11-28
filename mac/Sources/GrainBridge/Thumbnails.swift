// Stock list thumbnails: each film rendered small on the open image (IMPLEMENTATION Step 11).
// Real renders through the helper's `thumbnail` command (about 30 ms each), not LUT approximations.
import CoreGraphics
import Foundation

extension BridgeModel {
    static let thumbnailLongSide = 120

    /// What the thumbnails depend on besides the film: when it changes they are redrawn.
    struct ThumbnailKey: Equatable {
        let input: URL
        let whiteBalance: WhiteBalance?
        let ev: Double
        let exposureEV: Double
        let formatLongEdgeMM: Double
        let grainActive: Bool
    }

    /// Renders every film's thumbnail with its own target print and the current settings.
    /// A newer call (or a new image) stops an older run between films.
    func renderThumbnails() async {
        guard let current = image, let catalog, let engine, let ev = current.lockedEV[look.metering] else { return }
        let key = ThumbnailKey(input: current.input, whiteBalance: current.whiteBalance, ev: ev, exposureEV: look.exposureEV,
                               formatLongEdgeMM: look.formatLongEdgeMM, grainActive: look.grainActive)
        guard key != thumbnailKey else { return }
        thumbnailKey = key
        for film in catalog.films {
            guard thumbnailKey == key else { return }
            var filmLook = look
            filmLook.film = film.id
            filmLook.paper = catalog.defaultPaper(for: film)
            var command = renderCommand(look: filmLook, image: current, outputSpace: "sRGB")
            command["command"] = .string("thumbnail")
            command["long_side"] = .number(Double(Self.thumbnailLongSide))
            command["limit_preview"] = nil
            do {
                let (_, reply) = try await engine.request(command)
                let frame = try loadFrame(reply, path: command["preview_path"]!.string)
                if thumbnailKey == key { thumbnails[film.id] = frame }
            } catch {
                return // a missing thumbnail is cosmetic; the main preview reports real errors
            }
        }
    }
}
