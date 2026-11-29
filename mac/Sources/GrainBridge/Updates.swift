// The update check (Forest, 2026-11-29; tmp/plans/2026-11-29-update-check.md). One anonymous request for this
// repository's GitHub releases, at each launch and only if the user agreed (asked once, on the second launch),
// or when asked from Help. Nothing about the user, their images or their use of the app is sent (CLAUDE.md
// non-negotiable 7). A newer release shows a banner whose Download opens its signed pkg in the browser.
import Foundation

/// A release newer than this app.
struct AvailableRelease: Equatable {
    let version: String
    let download: URL
    let page: URL
}

enum Updates {
    static let releasesURL = URL(string: "https://api.github.com/repos/foresthpark/grainbridge/releases")!

    enum Key {
        /// Bool, absent until the user answers the one question.
        static let consent = "updateChecks"
        static let includeBeta = "includeBetaUpdates"
        static let skipped = "skippedUpdateVersion"
        static let launches = "launchCount"
    }

    /// "v0.10.2" or "0.10.2" as [0, 10, 2]; nil for anything else.
    static func version(_ text: String) -> [Int]? {
        let parts = text.drop { $0 == "v" }.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard !parts.isEmpty, parts.allSatisfy({ $0 != nil }) else { return nil }
        return parts.compactMap { $0 }
    }

    /// Part by part, so 0.10.0 is newer than 0.9.0; missing parts count as 0.
    static func isNewer(_ candidate: [Int], than current: [Int]) -> Bool {
        for index in 0..<max(candidate.count, current.count) {
            let a = index < candidate.count ? candidate[index] : 0, b = index < current.count ? current[index] : 0
            if a != b { return a > b }
        }
        return false
    }

    /// The newest release in GitHub's releases list that is newer than `current`. Drafts never count, pre-releases
    /// only when included. Download is the release's pkg, or its page when it has none.
    static func newest(in json: Data, current: String, includeBeta: Bool) -> AvailableRelease? {
        guard let mine = version(current),
              let releases = try? JSONSerialization.jsonObject(with: json) as? [[String: Any]] else { return nil }
        var best: (number: [Int], release: AvailableRelease)?
        for release in releases {
            guard release["draft"] as? Bool != true, includeBeta || release["prerelease"] as? Bool != true,
                  let tag = release["tag_name"] as? String, let number = version(tag), isNewer(number, than: mine),
                  let page = (release["html_url"] as? String).flatMap(URL.init(string:)) else { continue }
            if let best, !isNewer(number, than: best.number) { continue }
            let assets = release["assets"] as? [[String: Any]] ?? []
            let pkg = assets.first { ($0["name"] as? String)?.hasSuffix(".pkg") == true }?["browser_download_url"] as? String
            best = (number, AvailableRelease(version: number.map(String.init).joined(separator: "."),
                                             download: pkg.flatMap(URL.init(string:)) ?? page, page: page))
        }
        return best?.release
    }

    static func fetch() async throws -> Data {
        var request = URLRequest(url: releasesURL, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("GrainBridge", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return data
    }
}

extension BridgeModel {
    /// Counts launches; on the second, asks once whether to check automatically.
    func noteLaunch() {
        let launches = defaults.integer(forKey: Updates.Key.launches) + 1
        defaults.set(launches, forKey: Updates.Key.launches)
        if launches >= 2, defaults.object(forKey: Updates.Key.consent) == nil { isAskingUpdateConsent = true }
    }

    func setUpdateConsent(_ isAllowed: Bool) async {
        defaults.set(isAllowed, forKey: Updates.Key.consent)
        if isAllowed { await checkForUpdates(manual: false) }
    }

    /// Automatic (at launch): only with consent and a release build, quiet on failure and for a skipped version.
    /// Manual (Help menu): always, and says what it found.
    /// ponytail: checks at launch only; a timer if people keep the app open for days.
    func checkForUpdates(manual: Bool, current: String? = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) async {
        guard let current else {
            if manual { status = "This is a development build, so it has no version to compare." }
            return
        }
        guard manual || defaults.bool(forKey: Updates.Key.consent) else { return }
        guard let data = try? await fetchReleases() else {
            if manual { status = "Couldn't reach GitHub to check for updates. Try again later." }
            return
        }
        let newest = Updates.newest(in: data, current: current, includeBeta: defaults.bool(forKey: Updates.Key.includeBeta))
        if let newest, manual || newest.version != defaults.string(forKey: Updates.Key.skipped) {
            availableUpdate = newest
        } else if manual {
            status = "Grain Bridge \(current) is the latest version."
        }
    }

    func skipAvailableUpdate() {
        if let availableUpdate { defaults.set(availableUpdate.version, forKey: Updates.Key.skipped) }
        availableUpdate = nil
    }
}
