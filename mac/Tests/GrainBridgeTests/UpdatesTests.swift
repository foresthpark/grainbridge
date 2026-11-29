import Foundation
import XCTest
@testable import GrainBridge

/// The update check without the network: versions, which release counts, and when it may run.
@MainActor
final class UpdatesTests: XCTestCase {
    private static let suiteName = "grain-bridge-update-tests"
    private var defaults: UserDefaults!

    override func setUp() {
        defaults = UserDefaults(suiteName: Self.suiteName)
        defaults.removePersistentDomain(forName: Self.suiteName)
    }

    override func tearDown() { defaults.removePersistentDomain(forName: Self.suiteName) }

    private func release(_ tag: String, prerelease: Bool = false, draft: Bool = false, pkg: Bool = true) -> [String: Any] {
        var assets: [[String: Any]] = [["name": "notes.txt", "browser_download_url": "https://example.com/notes.txt"]]
        if pkg { assets.append(["name": "Grain-Bridge-\(tag).pkg", "browser_download_url": "https://example.com/\(tag).pkg"]) }
        return ["tag_name": tag, "prerelease": prerelease, "draft": draft, "html_url": "https://example.com/\(tag)", "assets": assets]
    }

    private func json(_ releases: [[String: Any]]) throws -> Data { try JSONSerialization.data(withJSONObject: releases) }

    func testVersionsCompareNumerically() {
        XCTAssertEqual(Updates.version("v0.10.2"), [0, 10, 2])
        XCTAssertNil(Updates.version("beta-1"))
        XCTAssertNil(Updates.version("v1.0-rc1"))
        let order = ["0.1.0", "0.1.1", "0.2", "0.9.0", "0.10.0"].map { Updates.version($0)! }
        for (older, newer) in zip(order, order.dropFirst()) {
            XCTAssertTrue(Updates.isNewer(newer, than: older))
            XCTAssertFalse(Updates.isNewer(older, than: newer))
        }
        XCTAssertFalse(Updates.isNewer([0, 2], than: [0, 2, 0]), "equal versions are not newer")
    }

    func testPicksTheNewestUsableRelease() throws {
        let data = try json([release("v0.3.0", draft: true), release("v0.2.1", prerelease: true), release("v0.2.0"),
                             release("v0.1.1"), release("not-a-version")])
        XCTAssertEqual(Updates.newest(in: data, current: "0.1.0", includeBeta: false)?.version, "0.2.0")
        XCTAssertEqual(Updates.newest(in: data, current: "0.1.0", includeBeta: true)?.version, "0.2.1", "drafts never count")
        XCTAssertNil(Updates.newest(in: data, current: "0.2.0", includeBeta: false))
        let found = try XCTUnwrap(Updates.newest(in: data, current: "0.1.0", includeBeta: false))
        XCTAssertEqual(found.download.absoluteString, "https://example.com/v0.2.0.pkg")
        let noPkg = try json([release("v0.2.0", pkg: false)])
        XCTAssertEqual(Updates.newest(in: noPkg, current: "0.1.0", includeBeta: false)?.download.absoluteString, "https://example.com/v0.2.0",
                       "without a pkg, Download opens the release page")
    }

    /// The launch check runs every launch, but only with consent and on a release build.
    func testLaunchCheckNeedsConsent() async throws {
        let model = BridgeModel(defaults: defaults)
        var requests = 0
        let data = try json([release("v0.2.0")])
        model.fetchReleases = { requests += 1; return data }

        await model.checkForUpdates(manual: false, current: "0.1.0")
        XCTAssertEqual(requests, 0, "no request without consent")
        defaults.set(true, forKey: Updates.Key.consent)
        await model.checkForUpdates(manual: false, current: "0.1.0")
        await model.checkForUpdates(manual: false, current: "0.1.0")
        XCTAssertEqual(requests, 2, "every launch checks")
        XCTAssertEqual(model.availableUpdate?.version, "0.2.0")

        model.skipAvailableUpdate()
        await model.checkForUpdates(manual: false, current: "0.1.0")
        XCTAssertNil(model.availableUpdate, "a skipped version stays quiet")
        await model.checkForUpdates(manual: true, current: "0.1.0")
        XCTAssertEqual(model.availableUpdate?.version, "0.2.0", "asking from Help shows it anyway")
        await model.checkForUpdates(manual: false, current: nil)
        XCTAssertEqual(requests, 4, "a development build never checks by itself")
    }

    func testManualCheckSaysWhatItFound() async throws {
        let model = BridgeModel(defaults: defaults)
        model.fetchReleases = { try JSONSerialization.data(withJSONObject: [[String: Any]]()) }
        await model.checkForUpdates(manual: true, current: "0.1.1")
        XCTAssertEqual(model.status, "Grain Bridge 0.1.1 is the latest version.")
        model.fetchReleases = { throw URLError(.notConnectedToInternet) }
        await model.checkForUpdates(manual: true, current: "0.1.1")
        XCTAssertEqual(model.status, "Couldn't reach GitHub to check for updates. Try again later.")
    }

    func testAsksOnceOnTheSecondLaunch() {
        let model = BridgeModel(defaults: defaults)
        model.noteLaunch()
        XCTAssertFalse(model.isAskingUpdateConsent, "not on the first launch")
        model.noteLaunch()
        XCTAssertTrue(model.isAskingUpdateConsent)
        model.isAskingUpdateConsent = false
        defaults.set(false, forKey: Updates.Key.consent)
        model.noteLaunch()
        XCTAssertFalse(model.isAskingUpdateConsent, "an answer is final")
    }
}
