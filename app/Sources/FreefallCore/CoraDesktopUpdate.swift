import Foundation

/// CORA Desktop update check: one GET to the public GitHub releases API.
/// Freefall's signed updater stays off for this app; this only tells the user
/// a newer CORA Desktop release exists and where to download it.
public enum CoraDesktopUpdate {
    public static let repo = "Carecircle-me/CORA-Desktop"
    public static let latestURL = URL(string: "https://api.github.com/repos/\(repo)/releases/latest")!
    public static let releasesPage = URL(string: "https://github.com/\(repo)/releases")!
    public static let userAgent = "CORA-Desktop-update-check"

    public struct Offer: Equatable, Sendable {
        public var version: String
        public var page: URL
        public var download: URL
    }

    public enum Outcome: Equatable, Sendable {
        case upToDate(current: String)
        case available(Offer, current: String)
        case noRelease
        case failed(String)
    }

    struct Release: Decodable {
        var tag_name: String
        var html_url: String
        var draft: Bool?
        var prerelease: Bool?
        var assets: [Asset]
    }

    struct Asset: Decodable {
        var name: String
        var browser_download_url: String
    }

    /// `v0.3.1` or `0.3.1`. Nil when the tag is not MAJOR.MINOR.PATCH.
    public static func version(fromTag tag: String) -> String? {
        let trimmed = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        let raw = trimmed.first == "v" || trimmed.first == "V" ? String(trimmed.dropFirst()) : trimmed
        return UpdateCheck.Version(raw) != nil ? raw : nil
    }

    public static func currentVersion(
        bundle: [String: Any]? = Bundle.main.infoDictionary
    ) -> String {
        (bundle?["CFBundleShortVersionString"] as? String).flatMap { UpdateCheck.Version($0) != nil ? $0 : nil }
            ?? Freefall.version
    }

    public static func parse(status: Int, data: Data, current: String) -> Outcome {
        if status == 404 { return .noRelease }
        guard status == 200 else { return .failed("Could not check for a CORA Desktop update. Try again later.") }
        guard let release = try? JSONDecoder().decode(Release.self, from: data),
              release.draft != true, release.prerelease != true,
              let version = version(fromTag: release.tag_name),
              let page = URL(string: release.html_url), allowed(page)
        else { return .failed("Could not read the CORA Desktop release. Try again later.") }
        guard UpdateCheck.isNewer(version, than: current) else { return .upToDate(current: current) }
        let download = dmgURL(in: release.assets) ?? page
        return .available(Offer(version: version, page: page, download: download), current: current)
    }

    /// Only GitHub URLs for this repo. The app opens these in the browser.
    public static func allowed(_ url: URL) -> Bool {
        guard url.scheme == "https", let host = url.host?.lowercased() else { return false }
        if host == "github.com" {
            return url.path.hasPrefix("/\(repo)/")
        }
        return host == "objects.githubusercontent.com" || host == "release-assets.githubusercontent.com"
    }

    static func dmgURL(in assets: [Asset]) -> URL? {
        let preferred = assets.first { $0.name == "CORA-Desktop.dmg" }
            ?? assets.first { $0.name.lowercased().hasSuffix(".dmg") }
        guard let raw = preferred?.browser_download_url, let url = URL(string: raw), allowed(url) else {
            return nil
        }
        return url
    }

    public static func note(for offer: Offer, current: String) -> String {
        "CORA Desktop \(offer.version) is available (you have \(current))."
    }

    public static func statusLine(_ outcome: Outcome) -> String {
        switch outcome {
        case .upToDate(let current):
            return "CORA Desktop \(current) is up to date."
        case .available(let offer, let current):
            return note(for: offer, current: current)
        case .noRelease:
            return "No CORA Desktop release is published yet."
        case .failed(let message):
            return message
        }
    }
}
