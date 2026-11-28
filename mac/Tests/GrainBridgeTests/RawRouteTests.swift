import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import GrainBridge

/// The raw route and Capture One white balance matching, against the real helper and without Capture One.
@MainActor
final class RawRouteTests: XCTestCase {
    private let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../..").standardized
    private var directory: URL!
    private var defaults: UserDefaults!
    private static let suiteName = "grain-bridge-raw-tests"
    private var raw: URL { repo.appendingPathComponent("test_raws/Canon-eos-r-raw-00004.cr3") }

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("raw-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defaults = UserDefaults(suiteName: Self.suiteName)
        defaults.removePersistentDomain(forName: Self.suiteName)
    }

    override func tearDownWithError() throws {
        if let directory { try? FileManager.default.removeItem(at: directory) }
        defaults?.removePersistentDomain(forName: Self.suiteName)
    }

    // MARK: Without the helper

    func testDefaultSourceIsRawAndOnlyCameraRawsQualify() {
        XCTAssertEqual(ImageSource.preferred(in: defaults), .raw)
        defaults.set("edit", forKey: ImageSource.defaultsKey)
        XCTAssertEqual(ImageSource.preferred(in: defaults), .captureOneEdit)
        XCTAssertTrue(ImageSource.isRaw(URL(fileURLWithPath: "/x/a.CR3")))
        XCTAssertTrue(ImageSource.isRaw(URL(fileURLWithPath: "/x/a.RAF")))
        XCTAssertFalse(ImageSource.isRaw(URL(fileURLWithPath: "/x/a.tif")))
        XCTAssertFalse(ImageSource.isRaw(URL(fileURLWithPath: "/x/a.jpg")))
    }

    /// Capture One's crop: centre and size in pixels, bottom-left origin, to fractions from the top left.
    func testCropRectFromCaptureOne() throws {
        let rect = try XCTUnwrap(CaptureOne.cropRect("3360,3360,3360,2240", image: "6720x4480"))
        XCTAssertEqual(rect.minX, 0.25, accuracy: 1e-9)
        XCTAssertEqual(rect.minY, 0, accuracy: 1e-9, "a crop high in the frame (large centerY) is near the top")
        XCTAssertEqual(rect.width, 0.5, accuracy: 1e-9)
        XCTAssertEqual(rect.height, 0.5, accuracy: 1e-9)
        XCTAssertNil(CaptureOne.cropRect(nil, image: "6720x4480"))
        let selection = try CaptureOne.parseSelection("""
        document_name: s
        document_kind: session
        selected_count: 1
        variant: v
          image_path: /x/a.cr3
          image_dimensions: 6720x4480
          crop_size: 3360x2240
          crop: 3360,2240,3360,2240
        """)
        XCTAssertEqual(selection.cropRect, CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5))
    }

    /// The ported matrix is the identity at the helper's neutral setting, warms and cools the right way, and the
    /// solver finds a known setting again from the colour balance it produces.
    func testWhiteBalanceModelSolvesItsOwnPrediction() {
        let mean = SIMD3(0.20, 0.21, 0.19)
        XCTAssertEqual(WhiteBalanceModel.predictedRatios(neutralMean: mean, .neutral), SIMD2(log(0.20 / 0.21), log(0.19 / 0.21)))
        let warm = WhiteBalanceModel.predictedRatios(neutralMean: mean, WhiteBalance(temperature: 8000, tint: 1))
        let cool = WhiteBalanceModel.predictedRatios(neutralMean: mean, WhiteBalance(temperature: 4000, tint: 1))
        XCTAssertGreaterThan(warm.x, cool.x, "a higher temperature setting makes the image redder (helper measured 2026-11-28)")
        XCTAssertLessThan(warm.y, cool.y)
        for known in [WhiteBalance(temperature: 3200, tint: 0.9), WhiteBalance(temperature: 5200, tint: 1.1),
                      WhiteBalance(temperature: 9000, tint: 1.3)] {
            let target = WhiteBalanceModel.predictedRatios(neutralMean: mean, known)
            let found = WhiteBalanceModel.solve(neutralMean: mean, target: target)
            XCTAssertEqual(found.temperature, known.temperature, accuracy: known.temperature * 0.005, "\(known)")
            XCTAssertEqual(found.tint, known.tint, accuracy: 0.005, "\(known)")
        }
        // A Capture One white balance beyond the helper's range (a 12930 K variant on 2026-11-28) ends on a limit.
        XCTAssertEqual(WhiteBalance(temperature: 25000, tint: 0.94).limitReached, "warmest setting, 25000 K")
        XCTAssertNil(WhiteBalance(temperature: 5199, tint: 1).limitReached)
    }

    func testColourBalanceSkipsBlackClippedAndTellsBlackAndWhite() throws {
        // Left half mid grey, right quarter white (clipped), last quarter black: only the grey counts.
        let grey = try XCTUnwrap(ColourBalance.measure(image(width: 400, height: 100) { x, _ in
            x < 200 ? (128, 128, 128) : x < 300 ? (255, 255, 255) : (0, 0, 0)
        }))
        XCTAssertEqual(grey.usable, 0.5, accuracy: 0.01)
        XCTAssertEqual(grey.ratios.x, 0, accuracy: 1e-6)
        XCTAssertEqual(grey.ratios.y, 0, accuracy: 1e-6)
        XCTAssertLessThan(grey.chroma, BridgeModel.whiteBalanceMonochromeChroma)
        let warm = try XCTUnwrap(ColourBalance.measure(image(width: 100, height: 100) { _, _ in (170, 128, 100) }))
        XCTAssertGreaterThan(warm.ratios.x, 0)
        XCTAssertLessThan(warm.ratios.y, 0)
        XCTAssertGreaterThan(warm.chroma, BridgeModel.whiteBalanceMonochromeChroma)
    }

    // MARK: With the helper and a test raw

    /// The raw route reads the raw and never changes, moves or deletes it, whatever opens, loupes and closes.
    /// Without Capture One the match falls back to the camera's white balance and says why.
    func testRawRouteLeavesTheRawAloneAndFallsBackWithoutCaptureOne() async throws {
        let model = try await startedModel()
        defer { model.stop() }
        model.isCaptureOneRunning = { false }
        let before = try attributes(of: raw)
        let work = try workFolder()
        try await model.open(input: raw, source: .raw, workFolder: work, selection: selection(of: raw))
        let image = try XCTUnwrap(model.image)
        XCTAssertEqual(image.input, raw)
        XCTAssertEqual(image.cropFraction, 1, "a raw develops the whole frame")
        XCTAssertEqual(image.width, 6720)
        XCTAssertNil(image.whiteBalance)
        XCTAssertTrue(image.whiteBalanceNote?.contains("as-shot") == true, image.whiteBalanceNote ?? "no note")
        XCTAssertNotNil(model.preview)
        XCTAssertEqual(try model.applyRenderCommand(look: model.look, image: image)["input"]?.string, raw.path)

        await model.showLoupe(at: CGPoint(x: 0.5, y: 0.5))
        XCTAssertNil(model.errorMessage)
        let loupe = try XCTUnwrap(model.loupe)
        XCTAssertNil(loupe.crop, "a raw loupe is cut from a full render, no file")
        XCTAssertEqual(loupe.film?.width, Loupe.side)
        XCTAssertEqual(loupe.original?.width, Loupe.side)
        model.hideLoupe()
        model.closeImage()

        XCTAssertFalse(FileManager.default.fileExists(atPath: work.path), "the work folder goes with the image")
        XCTAssertEqual(try attributes(of: raw), before, "the raw is untouched")
    }

    /// A raw the helper cannot decode throws RawUnreadable, which openSelected answers by opening the Capture One edit.
    func testUnreadableRawThrowsRawUnreadable() async throws {
        let model = try await startedModel()
        defer { model.stop() }
        model.isCaptureOneRunning = { false }
        let fake = directory.appendingPathComponent("unknown-camera.cr3")
        try Data(repeating: 0x5A, count: 4096).write(to: fake)
        do {
            try await model.open(input: fake, source: .raw, workFolder: try workFolder(), selection: selection(of: fake))
            XCTFail("an unreadable raw must not open")
        } catch is BridgeModel.RawUnreadable {
            XCTAssertNil(model.image)
        }
    }

    /// End to end without Capture One: the helper's own original of the raw at a known white balance stands in for
    /// Capture One's proxy, and the match must find that white balance again and confirm it with a real render.
    /// This also catches a Negs change to the white balance maths the model ports.
    func testMatchFindsAKnownWhiteBalance() async throws {
        let model = try await startedModel()
        defer { model.stop() }
        let known = WhiteBalance(temperature: 4300, tint: 1.12)
        let reference = try await helperOriginal(model: model, balance: known)
        model.isCaptureOneRunning = { true }
        model.exportWhiteBalanceReference = { folder in
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appendingPathComponent("proxy.tif")
            try Self.write(reference, to: url)
            return url
        }
        try await model.open(input: raw, source: .raw, workFolder: try workFolder(), selection: selection(of: raw))
        let found = try XCTUnwrap(model.image?.whiteBalance, model.image?.whiteBalanceNote ?? "no note")
        print("match: \(found), \(model.image?.whiteBalanceNote ?? ""), took \(model.timings["White balance match"].map { "\($0)" } ?? "?")")
        print("timings: " + model.timings.map { "\($0.key) \($0.value)" }.sorted().joined(separator: "; "))
        XCTAssertEqual(found.temperature, known.temperature, accuracy: known.temperature * 0.03)
        XCTAssertEqual(found.tint, known.tint, accuracy: 0.03)
        XCTAssertTrue(model.image?.whiteBalanceNote?.contains("fit good") == true, model.image?.whiteBalanceNote ?? "")
        let image = try XCTUnwrap(model.image)
        // Every render of the raw carries the matched white balance: Apply, previews and the exposure metering.
        for command in [try model.applyRenderCommand(look: model.look, image: image),
                        model.renderCommand(look: model.look, image: image, outputSpace: "sRGB"),
                        model.meteringCommand(look: model.look, image: image)] {
            XCTAssertEqual(command["params"]?["io.raw_white_balance.mode"].string, "custom")
            XCTAssertEqual(command["params"]?["io.raw_white_balance.temperature"].double ?? 0, found.temperature, accuracy: 1e-9)
        }
    }

    /// A proxy that Capture One shows in black and white cannot carry a white balance.
    func testBlackAndWhiteProxyFallsBackToAsShot() async throws {
        let model = try await startedModel()
        defer { model.stop() }
        let grey = image(width: 400, height: 300) { x, _ in let v = UInt8(40 + x / 2); return (v, v, v) }
        model.isCaptureOneRunning = { true }
        model.exportWhiteBalanceReference = { folder in
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appendingPathComponent("proxy.tif")
            try Self.write(grey, to: url)
            return url
        }
        try await model.open(input: raw, source: .raw, workFolder: try workFolder(), selection: selection(of: raw))
        XCTAssertNil(model.image?.whiteBalance)
        XCTAssertTrue(model.image?.whiteBalanceNote?.contains("black and white") == true, model.image?.whiteBalanceNote ?? "")
    }

    /// The real raw route against a running Capture One: Open from the raw, Capture One's proxy, the match.
    /// Opt in with GRAINBRIDGE_LIVE_C1=1 and GRAINBRIDGE_APPLESCRIPT, only on the throwaway documents (it exports a clone).
    func testLiveRawOpenMatchesCaptureOne() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["GRAINBRIDGE_LIVE_C1"] == "1", "live Capture One test not enabled")
        let selection = try await CaptureOne.selection()
        try XCTSkipUnless(["c1-spike", "c1-spike-catalog"].contains((selection.documentName as NSString).deletingPathExtension),
                          "open a throwaway document, not \(selection.documentName)")
        // Variant 1 of the Canon raw (the user's selection may carry an extreme white balance; restored at the end).
        let selected = try await CaptureOne.selectedVariants().map(\.id)
        let canon = try osascript("tell application \"Capture One\" to tell current document to return id of first variant of (first image whose name is \"Canon-eos-r-raw-00004.cr3\")")
        try await CaptureOne.select([canon])
        let opened = try await CaptureOne.selection()
        let model = try await startedModel()
        defer { model.stop() }
        let before = try attributes(of: opened.imagePath)
        await model.openSelected(source: .raw)
        XCTAssertNil(model.errorMessage)
        let image = try XCTUnwrap(model.image)
        print("LIVE \(opened.imagePath.lastPathComponent): \(image.whiteBalanceNote ?? "no note"); "
              + model.timings.map { "\($0.key) \($0.value)" }.sorted().joined(separator: "; "))
        XCTAssertEqual(image.source, .raw)
        XCTAssertNotNil(image.whiteBalance, image.whiteBalanceNote ?? "")
        XCTAssertTrue(image.whiteBalanceNote?.contains("fit good") == true, image.whiteBalanceNote ?? "")
        model.closeImage()
        XCTAssertEqual(try attributes(of: opened.imagePath), before, "the raw is untouched")

        // The same image from its Capture One edit, for the open time comparison.
        model.timings = [:]
        await model.openSelected(source: .captureOneEdit)
        XCTAssertNil(model.errorMessage)
        print("LIVE edit route: " + model.timings.map { "\($0.key) \($0.value)" }.sorted().joined(separator: "; "))
        model.closeImage()
        try await CaptureOne.select(selected)
    }

    /// The match on each test raw (Canon, portrait Fuji, 61 MP Sony), live in c1-spike. The raws are selected while
    /// browsing test_raws (the Sony is not in the session's All Images); the collection and selection are restored.
    func testLiveMatchOnEveryTestRaw() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["GRAINBRIDGE_LIVE_C1"] == "1", "live Capture One test not enabled")
        let selection = try await CaptureOne.selection()
        try XCTSkipUnless((selection.documentName as NSString).deletingPathExtension == "c1-spike", "open c1-spike, not \(selection.documentName)")
        let selected = try await CaptureOne.selectedVariants().map(\.id)
        let folder = repo.appendingPathComponent("test_raws").path
        defer {
            _ = try? osascript("tell application \"Capture One\" to set current collection of current document to collection \"All Images\" of current document")
        }
        let model = try await startedModel()
        defer { model.stop() }
        for name in ["Canon-eos-r-raw-00004.cr3", "DSCF8527.RAF", "9266897594.arw"] {
            let id = try osascript("""
            tell application "Capture One"
            set doc to current document
            browse doc to path "\(folder)"
            delay 1
            return id of first variant of (first image of (current collection of doc) whose name is "\(name)")
            end tell
            """)
            try await CaptureOne.select([id])
            let raw = repo.appendingPathComponent("test_raws/\(name)")
            let unchanged = try attributes(of: raw)
            model.timings = [:]
            await model.openSelected(source: .raw)
            XCTAssertNil(model.errorMessage, name)
            let image = try XCTUnwrap(model.image, name)
            print("LIVE \(name) \(image.width)x\(image.height): \(image.whiteBalanceNote ?? "no note"); open \(model.timings.first { $0.key.hasPrefix("Open") }?.value ?? .zero)")
            XCTAssertTrue(image.whiteBalanceNote?.contains("fit good") == true, "\(name): \(image.whiteBalanceNote ?? "")")
            model.closeImage()
            XCTAssertEqual(try attributes(of: raw), unchanged, "\(name) is untouched")
        }
        _ = try osascript("tell application \"Capture One\" to set current collection of current document to collection \"All Images\" of current document")
        try await CaptureOne.select(selected)
    }

    /// Apply from the raw puts the source's Capture One crop on the result. Live, c1-spike only: crops the Fuji
    /// variant for the test and restores its full frame and the selection afterwards; leaves one result file.
    func testLiveRawApplyCarriesTheCrop() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["GRAINBRIDGE_LIVE_C1"] == "1", "live Capture One test not enabled")
        let selection = try await CaptureOne.selection()
        try XCTSkipUnless((selection.documentName as NSString).deletingPathExtension == "c1-spike", "open c1-spike, not \(selection.documentName)")
        let selected = try await CaptureOne.selectedVariants().map(\.id)
        XCTAssertFalse(selected.isEmpty)
        let fuji = try osascript("tell application \"Capture One\" to tell current document to return id of first variant of (first image whose name is \"DSCF8527.RAF\")")
        let crop = CGRect(x: 0.1, y: 0.2, width: 0.5, height: 0.6)
        func setFujiCrop(_ values: String) throws {
            _ = try osascript("tell application \"Capture One\" to tell current document to set crop of (first variant whose id is \"\(fuji)\") to {\(values)}")
        }
        try setFujiCrop("\((crop.midX) * 5152), \((1 - crop.midY) * 7728), \(crop.width * 5152), \(crop.height * 7728)")
        defer { try? setFujiCrop("2576, 3864, 5152, 7728") }
        try await CaptureOne.select([fuji])

        let model = try await startedModel()
        defer { model.stop() }
        await model.openSelected(source: .raw)
        XCTAssertNil(model.errorMessage)
        await model.apply()
        await model.placing?.value
        XCTAssertNil(model.errorMessage)
        XCTAssertFalse(model.status?.contains("uncropped") ?? true, model.status ?? "")
        let placed = try XCTUnwrap(model.records.all().last?.output)
        let values = try osascript("""
        tell application "Capture One" to tell current document
        set v to first variant of (first image whose path is "\(placed)")
        return ((crop centerX of v) as text) & "," & ((crop centerY of v) as text) & "," & ((crop width of v) as text) & "," & ((crop height of v) as text)
        end tell
        """).split(separator: ",").compactMap { Double($0) }
        print("LIVE crop on \(URL(fileURLWithPath: placed).lastPathComponent): \(values)")
        XCTAssertEqual(values.count, 4)
        let read = CaptureOne.cropRect(values.map { String($0) }.joined(separator: ","), image: "5152x7728")
        XCTAssertEqual(read?.minX ?? -1, crop.minX, accuracy: 0.001)
        XCTAssertEqual(read?.minY ?? -1, crop.minY, accuracy: 0.001)
        XCTAssertEqual(read?.width ?? -1, crop.width, accuracy: 0.001)
        XCTAssertEqual(read?.height ?? -1, crop.height, accuracy: 0.001)
        try await CaptureOne.select(selected)
        let restored = try await CaptureOne.selectedVariants().map(\.id)
        XCTAssertEqual(restored, selected, "the user's selection is back")
    }

    private func osascript(_ source: String) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", source]
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        process.waitUntilExit()
        return String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    // MARK: Helpers

    private func startedModel() async throws -> BridgeModel {
        let helper = repo.appendingPathComponent("vendor/negs/target/release/spektrafilm-native")
        try XCTSkipUnless(FileManager.default.isExecutableFile(atPath: helper.path), "helper not built")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: raw.path), "test raw not in test_raws/")
        setenv("GRAINBRIDGE_HELPER", helper.path, 1)
        setenv("GRAINBRIDGE_DATA", repo.appendingPathComponent("vendor/negs/data").path, 1)
        let model = BridgeModel(defaults: defaults)
        await model.start()
        XCTAssertNil(model.errorMessage)
        return model
    }

    private func helperOriginal(model: BridgeModel, balance: WhiteBalance) async throws -> CGImage {
        let engine = try XCTUnwrap(model.engine)
        let command = model.originalCommand(input: raw, whiteBalance: balance)
        let (_, reply) = try await engine.request(command)
        return try model.loadFrame(reply, path: command["preview_path"]!.string)
    }

    private func selection(of url: URL) -> Selection {
        Selection(documentName: "test", isSession: true, capturesFolder: nil, imagePath: url, variantName: "raw", cropFraction: 1)
    }

    private func workFolder() throws -> URL {
        let folder = directory.appendingPathComponent("work-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private func attributes(of url: URL) throws -> [String] {
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        return ["\(values.fileSize ?? -1)", "\(values.contentModificationDate?.timeIntervalSince1970 ?? -1)"]
    }

    private func image(width: Int, height: Int, pixel: (Int, Int) -> (UInt8, UInt8, UInt8)) -> CGImage {
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let (r, g, b) = pixel(x, y)
                bytes[(y * width + x) * 4] = r
                bytes[(y * width + x) * 4 + 1] = g
                bytes[(y * width + x) * 4 + 2] = b
            }
        }
        let provider = CGDataProvider(data: Data(bytes) as CFData)!
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    }

    private static func write(_ image: CGImage, to url: URL) throws {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.tiff.identifier as CFString, 1, nil) else {
            throw EngineError(message: "cannot write \(url.path)")
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw EngineError(message: "cannot write \(url.path)") }
    }
}
