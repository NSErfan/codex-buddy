import Foundation
import XCTest
@testable import CodexBuddyCore

final class WorkMetadataLiveTests: XCTestCase {
    func testConfiguredJiraItem() async throws {
        guard let url = ProcessInfo.processInfo.environment["CODEX_BUDDY_LIVE_JIRA_URL"], !url.isEmpty else {
            throw XCTSkip("Set CODEX_BUDDY_LIVE_JIRA_URL to exercise the authenticated local CLI.")
        }
        let reference = try WorkReference.parse(url, kind: .jira)
        let metadata = try await LocalWorkMetadataProvider().metadata(for: reference)
        XCTAssertEqual(metadata.reference, reference)
        XCTAssertFalse(metadata.title.isEmpty)
        XCTAssertFalse(metadata.status.isEmpty)
    }

    func testConfiguredPullRequest() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let url = environment["CODEX_BUDDY_LIVE_PR_URL"], !url.isEmpty else {
            throw XCTSkip("Set CODEX_BUDDY_LIVE_PR_URL to exercise the authenticated local CLI.")
        }
        let reference = try WorkReference.parse(url, kind: .pullRequest)
        let metadata = try await LocalWorkMetadataProvider(jiraSite: environment["CODEX_BUDDY_LIVE_JIRA_SITE"]).metadata(for: reference)
        XCTAssertEqual(metadata.reference, reference)
        XCTAssertFalse(metadata.title.isEmpty)
        XCTAssertFalse(metadata.status.isEmpty)
    }
}
