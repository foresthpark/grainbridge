// Strength on screen (IMPLEMENTATION Step 27): the preview, thumbnails and compare grid blend the film with the
// original. Apply's full-resolution blend is in Apply.swift.
import CoreGraphics
import CoreImage
import Foundation

extension BridgeModel {
    /// Remakes `displayedPreview`: the film at full strength; else the exact grain-keeping blend when a grain-free
    /// preview of this look and size exists, or a plain blend meanwhile (while dragging, or with grain off).
    /// Called after each render and look change, so views read a stored image instead of blending per redraw.
    /// While dragging, a plain blend at drag size keeps each tick cheap (18 ms at 2400 px, about 3 at 1000).
    func updateDisplayedPreview(isDragging: Bool = false) {
        displayedPreview = blendedPreview(isDragging: isDragging)
    }

    private func blendedPreview(isDragging: Bool) -> CGImage? {
        guard let preview, effectiveStrength < 1, let original else { return preview }
        let film = CIImage(cgImage: preview)
        if isDragging {
            let scale = min(1, Self.dragLongEdge / Double(max(preview.width, preview.height)))
            let small = film.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            return Blend.cgImage(Blend.plain(film: small, original: CIImage(cgImage: original), strength: effectiveStrength)) ?? preview
        }
        if let withoutGrain = previewWithoutGrain, previewWithoutGrainLook == look.withoutStrength,
           withoutGrain.width == preview.width, withoutGrain.height == preview.height,
           let exact = try? Blend.keepingGrain(film: film, filmWithoutGrain: CIImage(cgImage: withoutGrain),
                                                original: CIImage(cgImage: original), strength: effectiveStrength) {
            return Blend.cgImage(exact) ?? preview
        }
        return Blend.plain(film: preview, original: original, strength: effectiveStrength) ?? preview
    }

    /// A grid cell at `strength` (nil is full): a plain blend with the original.
    func blended(_ frame: CGImage, strength: Double?) -> CGImage {
        guard image?.handedTIFF != nil, let strength, strength < 1, let original else { return frame }
        return Blend.plain(film: frame, original: original, strength: strength) ?? frame
    }

    /// Blends the stored thumbnails at the current strength into `blendedThumbnails`, once per settled change, so the
    /// stock list reads images instead of blending 75 per redraw (about 50 ms each time). A plain blend, since grain
    /// does not show at that size.
    func updateBlendedThumbnails(only film: String? = nil) {
        guard effectiveStrength < 1, let original else {
            // Assigning an empty dictionary still notifies every row.
            if !blendedThumbnails.isEmpty { blendedThumbnails = [:] }
            blendedThumbnailsStrength = nil
            return
        }
        // Thumbnails that re-render blend one by one (`only:`), so a full pass at the same strength has nothing new.
        if film == nil, blendedThumbnailsStrength == effectiveStrength, blendedThumbnails.count == thumbnails.count { return }
        if film == nil { blendedThumbnailsStrength = effectiveStrength }
        for id in film.map({ [$0] }) ?? Array(thumbnails.keys) {
            guard let frame = thumbnails[id] else { continue }
            blendedThumbnails[id] = Blend.plain(film: frame, original: original, strength: effectiveStrength)
        }
    }

    /// Renders the settled preview again without grain, once per look and size, when strength needs it.
    func renderGrainFreePreview() async {
        guard effectiveStrength < 1, look.grainActive, let preview, let current = image, let engine,
              current.lockedEV[look.metering] != nil else { return }
        let target = look.withoutStrength
        if previewWithoutGrainLook == target, previewWithoutGrain?.width == preview.width { return }
        var command = renderCommand(look: look.withoutGrain, image: current, outputSpace: "sRGB")
        let longEdge = Self.settledLongEdge * zoom
        if longEdge < current.previewLongEdge { command["interactive_scale"] = .number(longEdge / current.previewLongEdge) }
        do {
            let started = ContinuousClock.now
            guard let (_, reply) = try await engine.latestRequest(command, slot: "preview-nograin") else { return }
            timings["Preview without grain"] = ContinuousClock.now - started
            previewWithoutGrain = try loadFrame(reply, path: command["preview_path"]!.string)
            previewWithoutGrainLook = target
            updateDisplayedPreview()
        } catch { errorMessage = error.localizedDescription }
    }
}
