// Stock list thumbnails: each film rendered small on the open image (IMPLEMENTATION Step 11).
// Real renders through the helper's `thumbnail` command (about 30 ms each), not LUT approximations.
import CoreGraphics
import Foundation

extension BridgeModel {
    static let thumbnailLongSide = 120

    /// What the thumbnails depend on besides the film: when it changes they are redrawn. Grain, format, glow,
    /// halation and diffusion are left out: they don't show at 120 px, and a redraw costs about 2.3 s of engine time.
    struct ThumbnailKey: Equatable {
        let input: URL
        let whiteBalance: WhiteBalance?
        let ev: Double
        let exposureEV: Double
        let character: FilmCharacter?
    }

    /// Renders every film's thumbnail with its own target print and the current settings.
    /// A newer call (or a new image) stops an older run between films. A development time change redraws only the
    /// selected film's thumbnail: the others always show their stock's default development.
    func renderThumbnails() async {
        guard let current = image, let catalog, let engine, let ev = current.lockedEV[look.metering] else { return }
        let key = ThumbnailKey(input: current.input, whiteBalance: current.whiteBalance, ev: ev, exposureEV: look.exposureEV,
                               character: look.character?.thumbnailVisible)
        let selected = catalog.stock(look.film).map { thumbnailLook(for: $0, in: catalog) }
        let development = [selected?.filmDevelopmentMinutes, selected?.printDevelopmentMinutes]
        if key == thumbnailKey {
            guard development != thumbnailDevelopment, let film = catalog.stock(look.film) else { return }
            thumbnailDevelopment = development
            _ = await renderThumbnail(film, catalog: catalog, image: current, engine: engine, key: key)
            return
        }
        thumbnailKey = key
        thumbnailDevelopment = development
        for film in catalog.films {
            guard thumbnailKey == key, await renderThumbnail(film, catalog: catalog, image: current, engine: engine, key: key)
            else { return }
        }
    }

    /// The look a film's thumbnail shows: its target print, and the chosen development only for the selected film
    /// (the print's only while the thumbnail's paper is the chosen one).
    func thumbnailLook(for film: Stock, in catalog: Catalog) -> Look {
        var filmLook = film.id == look.film ? look : look.atDefaultDevelopment
        filmLook.film = film.id
        filmLook.paper = catalog.defaultPaper(for: film)
        // Only what shows at 120 px (see ThumbnailKey); grain off also renders faster.
        filmLook.grainActive = false
        filmLook.formatLongEdgeMM = Look.defaultFormatLongEdgeMM
        filmLook.strength = nil
        filmLook.character = look.character?.thumbnailVisible
        if filmLook.paper != look.paper { filmLook.printDevelopmentMinutes = nil }
        return filmLook
    }

    /// False when the helper failed: a missing thumbnail is cosmetic, and the main preview reports real errors.
    private func renderThumbnail(_ film: Stock, catalog: Catalog, image current: OpenImage, engine: EngineClient,
                                 key: ThumbnailKey) async -> Bool {
        var command = renderCommand(look: thumbnailLook(for: film, in: catalog), image: current, outputSpace: "sRGB")
        command["command"] = .string("thumbnail")
        command["long_side"] = .number(Double(Self.thumbnailLongSide))
        command["limit_preview"] = nil
        do {
            let (_, reply) = try await engine.request(command)
            let frame = try loadFrame(reply, path: command["preview_path"]!.string)
            if thumbnailKey == key {
                thumbnails[film.id] = frame
                updateBlendedThumbnails(only: film.id)
            }
            return true
        } catch {
            return false
        }
    }
}
