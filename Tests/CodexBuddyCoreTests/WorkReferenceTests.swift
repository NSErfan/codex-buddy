import XCTest
@testable import CodexBuddyCore

final class WorkReferenceTests: XCTestCase {
    func testJiraKeyRequiresKnownSiteAndNormalizes() throws {
        XCTAssertThrowsError(try WorkReference.parse("ios-123", kind: .jira))
        let reference = try WorkReference.parse("ios-123", kind: .jira, jiraSite: "Example.atlassian.net")
        XCTAssertEqual(reference.key, "IOS-123")
        XCTAssertEqual(reference.url, "https://example.atlassian.net/browse/IOS-123")
        XCTAssertEqual(reference, try WorkReference.parse(reference.url, kind: .jira))
    }

    func testRejectsNonIdentityURLs() {
        let invalid = ["http://github.com/a/b/pull/1", "https://user@github.com/a/b/pull/1", "https://github.com:443/a/b/pull/1", "https://github.com/a/b/pull/1/files", "https://enterprise.example/a/b/pull/1", "https://github.com/a/b/pull/01"]
        for url in invalid { XCTAssertThrowsError(try WorkReference.parse(url, kind: .pullRequest), url) }
        XCTAssertThrowsError(try WorkReference.parse("https://jira.example/browse/IOS-123/extra", kind: .jira))
        XCTAssertThrowsError(try WorkReference.parse("IOS-123", kind: .jira, jiraSite: "https://user@jira.example"))
    }

    func testCopiedLinksCanonicalizeTrackingParametersAndTrailingSlash() throws {
        XCTAssertEqual(try WorkReference.parse("https://github.com/a/b/pull/1/?x=1#discussion", kind: .pullRequest).url, "https://github.com/a/b/pull/1")
        XCTAssertEqual(try WorkReference.parse("https://jira.example/browse/IOS-1/?view=detail#activity", kind: .jira).url, "https://jira.example/browse/IOS-1")
    }

    func testPullRequestIdentity() throws {
        let reference = try WorkReference.parse("https://github.com/owner/repo/pull/24", kind: .pullRequest)
        XCTAssertEqual(reference.key, "owner/repo#24")
        XCTAssertEqual(reference, try WorkReference.parse("https://github.com/Owner/Repo/pull/24", kind: .pullRequest))
    }
}
