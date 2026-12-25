import Foundation
import Testing
@testable import FreefallCore

@Suite struct CoraDesktopUpdateTests {
    func release(tag: String, assets: String = "[]", draft: Bool = false) -> Data {
        Data("""
        {"tag_name":"\(tag)","html_url":"https://github.com/Carecircle-me/CORA-Desktop/releases/tag/\(tag)",
         "draft":\(draft),"prerelease":false,"assets":\(assets)}
        """.utf8)
    }

    @Test func newerReleaseOffersTheDmg() {
        let assets = """
        [{"name":"notes.txt","browser_download_url":"https://github.com/Carecircle-me/CORA-Desktop/releases/download/v0.3.2/notes.txt"},
         {"name":"CORA-Desktop.dmg","browser_download_url":"https://github.com/Carecircle-me/CORA-Desktop/releases/download/v0.3.2/CORA-Desktop.dmg"},
         {"name":"SHA256SUMS","browser_download_url":"https://github.com/Carecircle-me/CORA-Desktop/releases/download/v0.3.2/SHA256SUMS"}]
        """
        let outcome = CoraDesktopUpdate.parse(status: 200, data: release(tag: "v0.3.2", assets: assets), current: "0.3.0")
        guard case .available(let offer, let current) = outcome else {
            Issue.record("expected an offer, got \(outcome)")
            return
        }
        #expect(offer.version == "0.3.2")
        #expect(current == "0.3.0")
        #expect(offer.download.absoluteString.hasSuffix("/CORA-Desktop.dmg"))
        #expect(offer.sums?.absoluteString.hasSuffix("/SHA256SUMS") == true)
        #expect(CoraDesktopUpdate.note(for: offer, current: current)
            == "CORA Desktop 0.3.2 is available (you have 0.3.0).")
    }

    @Test func sameOrOlderReleaseIsUpToDate() {
        #expect(CoraDesktopUpdate.parse(status: 200, data: release(tag: "v0.3.0"), current: "0.3.0")
            == .upToDate(current: "0.3.0"))
        #expect(CoraDesktopUpdate.parse(status: 200, data: release(tag: "0.2.9"), current: "0.3.0")
            == .upToDate(current: "0.3.0"))
    }

    @Test func missingReleaseIsNotAnErrorBanner() {
        #expect(CoraDesktopUpdate.parse(status: 404, data: Data(), current: "0.3.0") == .noRelease)
        #expect(CoraDesktopUpdate.statusLine(.noRelease) == "No CORA Desktop release is published yet.")
    }

    @Test func draftAndBadTagAreRefused() {
        if case .failed = CoraDesktopUpdate.parse(status: 200, data: release(tag: "v0.3.2", draft: true), current: "0.3.0") {
        } else {
            Issue.record("draft release should be refused")
        }
        if case .failed = CoraDesktopUpdate.parse(status: 200, data: release(tag: "latest"), current: "0.3.0") {
        } else {
            Issue.record("non-semver tag should be refused")
        }
    }

    @Test func versionStripsTheTagPrefix() {
        #expect(CoraDesktopUpdate.version(fromTag: "v0.3.1") == "0.3.1")
        #expect(CoraDesktopUpdate.version(fromTag: "0.3.1") == "0.3.1")
        #expect(CoraDesktopUpdate.version(fromTag: "v0.3") == nil)
    }

    @Test func foreignAndHttpUrlsAreRefused() {
        let http = Data("""
        {"tag_name":"v0.3.2","html_url":"http://github.com/Carecircle-me/CORA-Desktop/releases/tag/v0.3.2",
         "draft":false,"prerelease":false,"assets":[]}
        """.utf8)
        let foreign = Data("""
        {"tag_name":"v0.3.2","html_url":"https://evil.example/Carecircle-me/CORA-Desktop/releases/tag/v0.3.2",
         "draft":false,"prerelease":false,"assets":[]}
        """.utf8)
        if case .failed = CoraDesktopUpdate.parse(status: 200, data: http, current: "0.3.0") {} else {
            Issue.record("http release page should be refused")
        }
        if case .failed = CoraDesktopUpdate.parse(status: 200, data: foreign, current: "0.3.0") {} else {
            Issue.record("foreign release page should be refused")
        }
        #expect(!CoraDesktopUpdate.allowed(URL(string: "https://evil.example/CORA-Desktop.dmg")!))
    }

    @Test func missingDmgFallsBackToTheReleasePage() {
        let outcome = CoraDesktopUpdate.parse(status: 200, data: release(tag: "v0.3.2"), current: "0.3.0")
        guard case .available(let offer, _) = outcome else {
            Issue.record("expected an offer, got \(outcome)")
            return
        }
        #expect(offer.download == offer.page)
        #expect(offer.sums == nil)
    }

    @Test func sha256SumsReadsTheDmgLine() {
        let sums = """
        aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa  notes.txt
        cfde240e70ee923e3c7048770f676ab73f20bfe727c739c2f7bba810f1f3b53b  CORA-Desktop.dmg
        """
        #expect(CoraDesktopUpdate.sha256(ofFileNamed: "CORA-Desktop.dmg", inSums: sums)
            == "cfde240e70ee923e3c7048770f676ab73f20bfe727c739c2f7bba810f1f3b53b")
        #expect(CoraDesktopUpdate.sha256(ofFileNamed: "CORA-Desktop.dmg", inSums: "nope") == nil)
    }
}
