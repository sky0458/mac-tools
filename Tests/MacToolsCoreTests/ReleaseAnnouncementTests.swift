import Foundation
import MacToolsCore
import Testing

struct ReleaseAnnouncementTests {
    @Test func offersOnlyANewerNumericVersionAtTheProjectReleasePage() throws {
        let release = try announcement(tag: "v1.10.0", page: "https://github.com/sky0458/mac-tools/releases/tag/v1.10.0")
        guard case .newer(let result) = try #require(release.compare(with: "1.9.9")) else {
            Issue.record("Expected the v1.10.0 release to be available.")
            return
        }
        #expect(result.version == "1.10.0")
        #expect(release.compare(with: "1.10.0") == .current)
        #expect(release.compare(with: "1.11.0") == .current)
    }

    @Test func rejectsDraftPrereleaseAndUntrustedDownloadPages() throws {
        let trusted = "https://github.com/sky0458/mac-tools/releases/tag/v2.0.0"
        #expect(try announcement(tag: "v2.0.0", page: trusted, draft: true).compare(with: "1.0.0") == nil)
        #expect(try announcement(tag: "v2.0.0", page: trusted, prerelease: true).compare(with: "1.0.0") == nil)
        #expect(try announcement(tag: "v2.0.0", page: trusted + "?redirect=somewhere").compare(with: "1.0.0") == nil)
        #expect(try announcement(tag: "v2.0.0", page: "https://example.test/release").compare(with: "1.0.0") == nil)
        #expect(try announcement(tag: "v2.0.0-rc.1", page: trusted).compare(with: "1.0.0") == nil)
    }

    private func announcement(tag: String, page: String, draft: Bool = false, prerelease: Bool = false) throws -> ReleaseAnnouncement {
        let json = try JSONSerialization.data(withJSONObject: [
            "tag_name": tag, "html_url": page, "draft": draft, "prerelease": prerelease,
        ])
        return try JSONDecoder().decode(ReleaseAnnouncement.self, from: json)
    }
}
