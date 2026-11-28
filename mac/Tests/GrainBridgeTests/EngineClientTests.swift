import CoreGraphics
import Foundation
import ImageIO
import XCTest
@testable import GrainBridge

/// A stand-in helper: answers each JSON line with its command and id, sleeps on "slow",
/// reports the protocol from its first argument, and exits on "crash".
private let fakeHelperSource = """
#!/usr/bin/env python3 -I
import json, sys, time
protocol = int(sys.argv[1])
for line in sys.stdin:
    request = json.loads(line)
    command = request["command"]
    if command == "crash":
        sys.exit(1)
    if command == "slow":
        time.sleep(0.3)
    result = {"protocol": protocol} if command == "catalog" else {"command": command, "render_id": request.get("render_id")}
    print(json.dumps({"id": request["id"], "result": result}), flush=True)
"""

final class EngineClientTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("engine-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    /// The fake helper ignores --data-dir, so the protocol goes in through a wrapper script.
    private func fakeClient(protocol version: Int = 1) throws -> EngineClient {
        let script = directory.appendingPathComponent("fake.py")
        try fakeHelperSource.write(to: script, atomically: true, encoding: .utf8)
        let wrapper = directory.appendingPathComponent("fake-helper")
        try "#!/bin/sh\nexec /usr/bin/env python3 -I '\(script.path)' \(version)\n".write(to: wrapper, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: wrapper.path)
        return EngineClient(paths: EnginePaths(helper: wrapper, data: directory), logURL: directory.appendingPathComponent("engine.log"))
    }

    func testFixtureRepliesDecode() throws {
        let folder = try XCTUnwrap(Bundle.module.url(forResource: "Fixtures/helper-8cff4c2", withExtension: nil))
        for name in ["render_auto_exposure", "original", "thumbnail", "save"] {
            let fixture = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: folder.appendingPathComponent("\(name).json")))
            XCTAssertNotEqual(fixture["reply.result"], .null, name)
        }
        let render = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: folder.appendingPathComponent("render_auto_exposure.json")))
        XCTAssertNotEqual(render["reply.result.film_histogram.ev"], .null, "the locked EV comes from here")
        XCTAssertGreaterThan(render["reply.result.width"].int, 0)
        let error = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: folder.appendingPathComponent("save_wrong_id.json")))
        XCTAssertTrue(error["reply.error"].string.hasPrefix("The preview changed"))
    }

    func testRefusesOtherProtocol() async throws {
        let client = try fakeClient(protocol: 2)
        defer { client.stop() }
        do {
            _ = try await client.catalog()
            XCTFail("expected a protocol error")
        } catch let error as EngineError {
            XCTAssertTrue(error.message.contains("protocol 2"))
        }
    }

    func testNewerPreviewReplacesWaitingOne() async throws {
        let client = try fakeClient()
        defer { client.stop() }
        let busy = Task { try await client.request(["command": .string("slow")]) }
        try await Task.sleep(for: .milliseconds(50))
        let older = Task { try await client.latestRequest(["command": .string("render")]) }
        try await Task.sleep(for: .milliseconds(50))
        let newer = Task { try await client.latestRequest(["command": .string("render")]) }
        _ = try await busy.value
        let olderResult = try await older.value
        let newerResult = try await newer.value
        XCTAssertNil(olderResult)
        XCTAssertEqual(newerResult?.result["command"].string, "render")
    }

    func testRenderThenSaveUsesTheRenderId() async throws {
        let client = try fakeClient()
        defer { client.stop() }
        _ = try await client.request(["command": .string("catalog")])
        let saved = try await client.renderThenSave(render: ["command": .string("render")], save: [:])
        XCTAssertEqual(saved["command"].string, "save")
        XCTAssertEqual(saved["render_id"].int, 2)
    }

    func testRelaunchesAfterCrash() async throws {
        let client = try fakeClient()
        defer { client.stop() }
        do {
            _ = try await client.request(["command": .string("crash")])
            XCTFail("expected the crash to surface")
        } catch let error as EngineError {
            XCTAssertTrue(error.message.contains("stopped unexpectedly"))
        }
        let catalog = try await client.catalog()
        XCTAssertEqual(catalog["protocol"].int, 1)
    }

    /// The real helper, when `just setup-mac` has built it.
    func testRealHelperRendersAndSaves() async throws {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../..").standardized
        let helper = repo.appendingPathComponent("vendor/negs/target/release/spektrafilm-native")
        try XCTSkipUnless(FileManager.default.isExecutableFile(atPath: helper.path), "helper not built")
        let client = EngineClient(paths: EnginePaths(helper: helper, data: repo.appendingPathComponent("vendor/negs/data")),
                                  logURL: directory.appendingPathComponent("engine.log"))
        defer { client.stop() }

        let catalog = try await client.catalog()
        let input = directory.appendingPathComponent("gradient.tif")
        try writeGradientTIFF(to: input)
        let render: [String: JSONValue] = [
            "command": .string("render"), "input": .string(input.path),
            "film": .string("kodak_portra_400"), "paper": .string("kodak_portra_endura"),
            "params": catalog["defaults"], "limit_preview": .bool(true),
            "preview_path": .string(directory.appendingPathComponent("preview.rgba").path),
        ]
        let (_, preview) = try await client.request(render)
        XCTAssertEqual(preview["width"].int, 64)
        let rgba = try Data(contentsOf: directory.appendingPathComponent("preview.rgba"))
        XCTAssertEqual(rgba.count, preview["width"].int * preview["height"].int * 4, "raw RGBA8, no header")

        let output = directory.appendingPathComponent("saved.tif")
        _ = try await client.renderThenSave(render: render, save: ["output": .string(output.path)])
        XCTAssertTrue(FileManager.default.fileExists(atPath: output.path))
    }

    private func writeGradientTIFF(to url: URL) throws {
        let width = 64, height = 48
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let colors = [CGColor(red: 0.1, green: 0.2, blue: 0.4, alpha: 1), CGColor(red: 0.9, green: 0.7, blue: 0.5, alpha: 1)]
        let gradient = try XCTUnwrap(CGGradient(colorsSpace: nil, colors: colors as CFArray, locations: nil))
        context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: width, y: height), options: [])
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, "public.tiff" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
    }
}
