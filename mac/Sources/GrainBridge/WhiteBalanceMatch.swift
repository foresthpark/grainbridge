// The raw route's white balance, matched to Capture One's (Forest, 2026-11-28).
//
// Capture One's Kelvin and tint do not mean the same as the helper's, and differ per camera profile, so they are not
// mapped. Instead Capture One exports a small proxy with the user's white balance, and the raw's temperature and tint
// are solved so the helper's uncoloured original has the proxy's overall colour balance. The helper develops a custom
// white balance as a fixed D65 development times one 3 × 3 matrix (Negs, crates/spektrafilm-io/src/white_balance.rs at
// 8cff4c2, GPL-3.0; ported below). That predicts any setting from one render; one more render through the helper's
// public protocol checks the result, and real renders refine it if the model and the helper disagree.
import CoreGraphics
import Foundation
import ImageIO
import simd

/// A raw's white balance as the helper takes it (`io.raw_white_balance`, custom mode).
struct WhiteBalance: Codable, Equatable {
    static let temperatures = 1667.0...25000.0  // the helper's limits
    static let tints = 0.25...4.0  // the helper allows (0, 4]
    static let neutral = WhiteBalance(temperature: 6504, tint: 1)  // the helper's identity: its plain D65 development

    var temperature: Double
    var tint: Double

    /// Which of the helper's limits this setting sits on, if any.
    var limitReached: String? {
        if temperature >= Self.temperatures.upperBound * 0.999 { return "warmest setting, 25000 K" }
        if temperature <= Self.temperatures.lowerBound * 1.001 { return "coolest setting, 1667 K" }
        if tint >= Self.tints.upperBound * 0.999 || tint <= Self.tints.lowerBound * 1.001 { return "tint limit" }
        return nil
    }

    var param: JSONValue {
        .object(["mode": .string("custom"), "temperature": .number(temperature), "tint": .number(tint)])
    }
}

/// An image's overall colour balance: the mean linear sRGB of its usable pixels.
struct ColourBalance {
    /// Pixels used: luminance above `darkest`, no channel above `brightest`. Both images are clipped to sRGB's 0...1
    /// first: the helper's frame is 8-bit sRGB, so a colour outside sRGB is clipped there too, and a saturated scene
    /// (an orange dune with almost no blue, 2026-11-28) still counts.
    static let darkest = 0.01, brightest = 0.9
    static let sampleLongEdge = 1000

    let mean: SIMD3<Double>
    /// Share of sampled pixels that were usable.
    let usable: Double
    /// Mean (max − min) / max over usable pixels: about 0 for a black-and-white image.
    let chroma: Double

    /// log(R/G) and log(B/G): what the match equalises. Brightness does not matter.
    var ratios: SIMD2<Double> { SIMD2(log(mean.x / mean.y), log(mean.z / mean.y)) }

    /// Measures `image` inside `region` (fractions of the image, top-left origin), colour-managed into linear sRGB.
    /// Point-sampled, so no averaging happens in a non-linear space.
    static func measure(_ image: CGImage, region: CGRect = CGRect(x: 0, y: 0, width: 1, height: 1)) -> ColourBalance? {
        let pixels = CGRect(x: region.minX * Double(image.width), y: region.minY * Double(image.height),
                            width: region.width * Double(image.width), height: region.height * Double(image.height)).integral
        guard let cropped = image.cropping(to: pixels), cropped.width > 0, cropped.height > 0 else { return nil }
        let scale = min(1, Double(sampleLongEdge) / Double(max(cropped.width, cropped.height)))
        let width = max(1, Int(Double(cropped.width) * scale)), height = max(1, Int(Double(cropped.height) * scale))
        guard let space = CGColorSpace(name: CGColorSpace.extendedLinearSRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 32, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.floatComponents.rawValue
                                          | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        context.interpolationQuality = .none
        context.draw(cropped, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let data = context.data else { return nil }
        let rowFloats = context.bytesPerRow / 4
        let floats = data.bindMemory(to: Float.self, capacity: rowFloats * height)
        var sum = SIMD3<Double>(repeating: 0), chromaSum = 0.0, count = 0
        for y in 0..<height {
            for x in 0..<width {
                let base = y * rowFloats + x * 4
                let pixel = simd_clamp(SIMD3(Double(floats[base]), Double(floats[base + 1]), Double(floats[base + 2])),
                                       SIMD3(repeating: 0), SIMD3(repeating: 1))
                let luminance = simd_dot(pixel, SIMD3(0.2126, 0.7152, 0.0722))
                let high = pixel.max()
                guard luminance >= darkest, high <= brightest else { continue }
                sum += pixel
                chromaSum += (high - pixel.min()) / high
                count += 1
            }
        }
        guard count > 0 else { return ColourBalance(mean: .zero, usable: 0, chroma: 0) }
        return ColourBalance(mean: sum / Double(count), usable: Double(count) / Double(width * height),
                             chroma: chromaSum / Double(count))
    }
}

/// The helper's custom white balance as a matrix on its D65 development (ported, see the file header).
enum WhiteBalanceModel {
    private static let cat02 = simd_double3x3(rows: [SIMD3(0.7328, 0.4296, -0.1624), SIMD3(-0.7036, 1.6975, 0.0061),
                                                     SIMD3(0.0030, 0.0136, 0.9834)])
    private static let srgbToXYZ = simd_double3x3(rows: [SIMD3(0.4124, 0.3576, 0.1805), SIMD3(0.2126, 0.7152, 0.0722),
                                                         SIMD3(0.0193, 0.1192, 0.9505)])
    private static let acesToXYZ = simd_double3x3(rows: [SIMD3(0.9525523959, 0.0, 0.0000936786),
                                                         SIMD3(0.3439664498, 0.7281660966, -0.0721325464),
                                                         SIMD3(0.0, 0.0, 1.0088251844)])

    /// CIE daylight locus at 4000 K and above, Kang 2002 Planckian locus below; XYZ with Y = 1.
    static func whitepoint(_ t: Double) -> SIMD3<Double> {
        let x: Double
        if t >= 4000 {
            x = t <= 7000 ? -4.607e9 / pow(t, 3) + 2.9678e6 / pow(t, 2) + 99.11 / t + 0.244063
                : -2.0064e9 / pow(t, 3) + 1.9018e6 / pow(t, 2) + 247.48 / t + 0.237040
        } else {
            x = -0.2661239e9 / pow(t, 3) - 0.2343589e6 / pow(t, 2) + 0.8776956e3 / t + 0.179910
        }
        let y: Double
        if t >= 4000 { y = -3 * x * x + 2.87 * x - 0.275 }
        else if t <= 2222 { y = -1.1063814 * pow(x, 3) - 1.34811020 * pow(x, 2) + 2.18555832 * x - 0.20219683 }
        else { y = -0.9549476 * pow(x, 3) - 1.37418593 * pow(x, 2) + 2.09137015 * x - 0.16748867 }
        return SIMD3(x / y, 1, (1 - x - y) / y)
    }

    private static func adaptation(_ source: SIMD3<Double>, _ target: SIMD3<Double>) -> simd_double3x3 {
        let ratio = (cat02 * target) / (cat02 * source)
        return cat02.inverse * simd_double3x3(diagonal: ratio) * cat02
    }

    /// Linear sRGB of the D65 development → linear sRGB at this white balance.
    static func matrix(_ balance: WhiteBalance) -> simd_double3x3 {
        if balance == .neutral { return matrix_identity_double3x3 }
        let temperatureAdjust = adaptation(whitepoint(balance.temperature), whitepoint(6504))
        let d65 = SIMD3(0.3127 / 0.3290, 1, (1 - 0.3127 - 0.3290) / 0.3290)
        let d60 = SIMD3(0.32168 / 0.33767, 1, (1 - 0.32168 - 0.33767) / 0.33767)
        let toAcesXYZ = adaptation(d65, d60)
        let tintXYZ = acesToXYZ * simd_double3x3(diagonal: SIMD3(1, balance.tint, 1)) * acesToXYZ.inverse
        return srgbToXYZ.inverse * toAcesXYZ.inverse * tintXYZ * temperatureAdjust * toAcesXYZ * srgbToXYZ
    }

    /// The colour ratios the helper's original would have at `balance`, from its mean at the neutral development.
    static func predictedRatios(neutralMean: SIMD3<Double>, _ balance: WhiteBalance) -> SIMD2<Double> {
        let mean = matrix(balance) * neutralMean
        return SIMD2(log(mean.x / mean.y), log(mean.z / mean.y))
    }

    /// Newton's method on log temperature and log tint, within the helper's limits.
    static func solve(neutralMean: SIMD3<Double>, target: SIMD2<Double>,
                      start: WhiteBalance = WhiteBalance(temperature: 5500, tint: 1)) -> WhiteBalance {
        var u = log(start.temperature), v = log(start.tint)
        let step = 1e-4
        func ratios(_ u: Double, _ v: Double) -> SIMD2<Double> {
            predictedRatios(neutralMean: neutralMean, clamped(u, v))
        }
        for _ in 0..<30 {
            let error = ratios(u, v) - target
            if max(abs(error.x), abs(error.y)) < 1e-6 { break }
            let du = (ratios(u + step, v) - ratios(u, v)) / step
            let dv = (ratios(u, v + step) - ratios(u, v)) / step
            let jacobian = simd_double2x2(columns: (du, dv))
            guard abs(jacobian.determinant) > 1e-12 else { break }
            let delta = jacobian.inverse * error
            u -= delta.x
            v -= delta.y
            let limited = clamped(u, v)
            u = log(limited.temperature)
            v = log(limited.tint)
        }
        return clamped(u, v)
    }

    /// One Newton step from `balance` using the model's slopes, for refining against a real render.
    static func correct(_ balance: WhiteBalance, neutralMean: SIMD3<Double>, error: SIMD2<Double>) -> WhiteBalance {
        let u = log(balance.temperature), v = log(balance.tint), step = 1e-4
        let here = predictedRatios(neutralMean: neutralMean, balance)
        let du = (predictedRatios(neutralMean: neutralMean, clamped(u + step, v)) - here) / step
        let dv = (predictedRatios(neutralMean: neutralMean, clamped(u, v + step)) - here) / step
        let jacobian = simd_double2x2(columns: (du, dv))
        guard abs(jacobian.determinant) > 1e-12 else { return balance }
        let delta = jacobian.inverse * error
        return clamped(u - delta.x, v - delta.y)
    }

    private static func clamped(_ u: Double, _ v: Double) -> WhiteBalance {
        WhiteBalance(temperature: min(max(exp(u), WhiteBalance.temperatures.lowerBound), WhiteBalance.temperatures.upperBound),
                     tint: min(max(exp(v), WhiteBalance.tints.lowerBound), WhiteBalance.tints.upperBound))
    }
}

/// Capture One's small export of the selected variant, running while the helper decodes the raw.
struct WhiteBalanceReference {
    let folder: URL
    let export: Task<URL, Error>
}

extension BridgeModel {
    /// Starts Capture One's reference export into `workFolder`, or nil when Capture One is not running: a script
    /// addressed to it would launch it (CLAUDE.md).
    func startWhiteBalanceReference(in workFolder: URL) -> WhiteBalanceReference? {
        guard isCaptureOneRunning() else { return nil }
        let folder = workFolder.appendingPathComponent("proxy-\(UUID().uuidString)")
        let export = exportWhiteBalanceReference
        return WhiteBalanceReference(folder: folder, export: Task {
            let started = ContinuousClock.now
            let url = try await export(folder)
            self.timings["White balance reference export"] = ContinuousClock.now - started
            return url
        })
    }

    /// How close the match must get, as the largest log-ratio error (about 1% in R/G or B/G).
    static let whiteBalanceTolerance = 0.01
    /// Below this share of usable pixels in either image, the match is not trusted.
    static let whiteBalanceMinimumUsable = 0.05
    /// A proxy this neutral is black and white in Capture One.
    static let whiteBalanceMonochromeChroma = 0.01
    static let whiteBalanceRefinements = 2

    /// Sets the open raw's white balance to Capture One's (see the file header), starting from `neutral`, the raw's
    /// original at the helper's neutral development. Falls back to the camera's as-shot white balance, with a note,
    /// when Capture One's image cannot be matched.
    func matchWhiteBalance(neutral neutralFrame: CGImage, reference: WhiteBalanceReference?) async {
        guard let current = image, current.source == .raw, let engine else { return }
        status = "Matching Capture One's white balance"
        let started = ContinuousClock.now
        defer { timings["White balance match"] = ContinuousClock.now - started }
        defer { if let reference { try? FileManager.default.removeItem(at: reference.folder) } }
        func asShot(_ reason: String) async {
            let note = "\(reason) The raw uses the camera's as-shot white balance."
            let command = originalCommand(input: current.input)
            guard let (_, reply) = try? await engine.request(command),
                  let frame = try? loadFrame(reply, path: command["preview_path"]!.string)
            else { return setWhiteBalance(nil, note: note, original: neutralFrame, workFolder: current.workFolder) }
            setWhiteBalance(nil, note: note, original: frame, workFolder: current.workFolder)
        }
        guard let reference else { return await asShot("Capture One is not running, so its white balance is unknown.") }
        do {
            let proxyURL = try await reference.export.value
            guard let proxy = try? Loupe.decode(proxyURL), let target = ColourBalance.measure(proxy) else {
                return await asShot("Capture One's reference image could not be read.")
            }
            if target.usable >= Self.whiteBalanceMinimumUsable && target.chroma < Self.whiteBalanceMonochromeChroma {
                return await asShot("Capture One shows this image in black and white.")
            }
            let region = current.selection.cropRect ?? CGRect(x: 0, y: 0, width: 1, height: 1)
            func measureOriginal(_ balance: WhiteBalance) async throws -> (CGImage, ColourBalance?) {
                let command = originalCommand(input: current.input, whiteBalance: balance)
                let (_, reply) = try await engine.request(command)
                let frame = try loadFrame(reply, path: command["preview_path"]!.string)
                return (frame, ColourBalance.measure(frame, region: region))
            }
            let neutral = ColourBalance.measure(neutralFrame, region: region)
            guard let neutral, target.usable >= Self.whiteBalanceMinimumUsable, neutral.usable >= Self.whiteBalanceMinimumUsable
            else { return await asShot("Too little of the image is usable for matching (mostly clipped or black).") }

            var balance = WhiteBalanceModel.solve(neutralMean: neutral.mean, target: target.ratios)
            var best: (balance: WhiteBalance, frame: CGImage, error: Double)?
            for attempt in 0...Self.whiteBalanceRefinements {
                let (frame, measured) = try await measureOriginal(balance)
                guard let measured, measured.usable > 0 else { break }
                let error = measured.ratios - target.ratios
                let size = max(abs(error.x), abs(error.y))
                if best == nil || size < best!.error { best = (balance, frame, size) }
                if size <= Self.whiteBalanceTolerance || attempt == Self.whiteBalanceRefinements { break }
                balance = WhiteBalanceModel.correct(balance, neutralMean: neutral.mean, error: error)
            }
            guard let best else { return await asShot("Capture One's white balance could not be matched.") }
            let fit = best.error <= Self.whiteBalanceTolerance ? "good" : "approximate"
            var note = String(format: "White balance matched to Capture One: %.0f K, tint %.2f (fit %@, within %.1f%%).",
                              best.balance.temperature, best.balance.tint, fit, best.error * 100)
            if best.error > Self.whiteBalanceTolerance, let limit = best.balance.limitReached {
                note = String(format: "Capture One's white balance is beyond what the raw can be developed at (%@). The closest, %.0f K and tint %.2f, is %.1f%% off: use the Capture One edit for this look.",
                              limit, best.balance.temperature, best.balance.tint, best.error * 100)
            }
            setWhiteBalance(best.balance, note: note, original: best.frame, workFolder: current.workFolder)
        } catch {
            await asShot("Capture One's white balance could not be matched (\(error.localizedDescription)).")
        }
    }
}
