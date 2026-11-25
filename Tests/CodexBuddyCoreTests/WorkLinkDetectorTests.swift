import XCTest
@testable import CodexBuddyCore

final class WorkLinkDetectorTests: XCTestCase {
    func testTitleWinsOverMessagesAndCodeExamplesAreIgnored() throws {
        let thread = ChatThread(id: "1", title: "Fix [IOS-123]", preview: "", workingDirectory: "", createdAt: .distantPast, updatedAt: .distantPast, isArchived: false)
        let messages = [ChatMessage(id: "m", role: .user, text: "Discuss IOS-123 and IOS-456. `IOS-987`\n```\nIOS-999\n```")]
        let links = WorkLinkDetector.detect(thread: thread, messages: messages, jiraSite: "jira.example")
        XCTAssertEqual(links.map(\.reference.key), ["IOS-123", "IOS-456"])
        XCTAssertEqual(links.map(\.confidence), [.high, .low])
        XCTAssertEqual(links.map(\.source), [.title, .message])
    }

    func testLaterExamplePullRequestRemainsASuggestion() {
        let thread = ChatThread(id: "1", title: "Investigate Jira and PR details in Chat Buddy headers", preview: "", workingDirectory: "", createdAt: .distantPast, updatedAt: .distantPast, isArchived: false)
        let messages = [
            ChatMessage(id: "1", role: .user, text: "Show Jira and PR details in chat headers."),
            ChatMessage(id: "2", role: .assistant, text: "For example, consider https://github.com/owner/repo/pull/12.")
        ]
        let links = WorkLinkDetector.detect(thread: thread, messages: messages)
        XCTAssertEqual(links.map(\.reference.key), ["owner/repo#12"])
        XCTAssertEqual(links.map(\.confidence), [.low])
    }

    func testFirstUserRequestCanIdentifySinglePullRequest() {
        let thread = ChatThread(id: "1", title: "Review changes", preview: "", workingDirectory: "", createdAt: .distantPast, updatedAt: .distantPast, isArchived: false)
        let messages = [ChatMessage(id: "1", role: .user, text: "[$pr-review](/Users/example/SKILL.md) https://github.com/owner/repo/pull/12")]
        let links = WorkLinkDetector.detect(thread: thread, messages: messages)
        XCTAssertEqual(links.map(\.confidence), [.high])
    }

    func testExamplesComparisonsAndMultiplePullRequestsStayLow() {
        let thread = ChatThread(id: "1", title: "Investigate changes", preview: "", workingDirectory: "", createdAt: .distantPast, updatedAt: .distantPast, isArchived: false)
        for request in [
            "Review this example: https://github.com/owner/repo/pull/12",
            "Use this reference while you fix the feature: https://github.com/owner/repo/pull/12",
            "Compare and review https://github.com/owner/repo/pull/12",
            "Review https://github.com/owner/repo/pull/12 and https://github.com/owner/repo/pull/13"
        ] {
            let links = WorkLinkDetector.detect(thread: thread, messages: [ChatMessage(id: "1", role: .user, text: request)])
            XCTAssertFalse(links.isEmpty)
            XCTAssertTrue(links.allSatisfy { $0.confidence == .low })
        }
    }

    func testModelNameInTitleIsNotStrongJiraEvidence() {
        let thread = ChatThread(id: "1", title: "Investigate GPT-6 behavior", preview: "", workingDirectory: "", createdAt: .distantPast, updatedAt: .distantPast, isArchived: false)
        let links = WorkLinkDetector.detect(thread: thread, messages: [], jiraSite: "jira.example")
        XCTAssertEqual(links.map(\.reference.key), ["GPT-6"])
        XCTAssertEqual(links.map(\.confidence), [.low])
    }

    func testExampleHostnameDoesNotMakeTitleLinkAnExample() {
        let thread = ChatThread(id: "1", title: "Fix https://jira.example/browse/IOS-1", preview: "", workingDirectory: "", createdAt: .distantPast, updatedAt: .distantPast, isArchived: false)
        let links = WorkLinkDetector.detect(thread: thread, messages: [])
        XCTAssertEqual(links.map(\.reference.key), ["IOS-1"])
        XCTAssertEqual(links.map(\.confidence), [.high])
    }

    func testBodyPrioritizesJiraSectionAndKeepsAmbiguousCandidates() {
        let links = WorkLinkDetector.detect(inPullRequestBody: "# Details\nIOS-1\n# Jira\nIOS-2\n# Other\nIOS-3", jiraSite: "jira.example")
        XCTAssertEqual(links.map(\.reference.key), ["IOS-1", "IOS-2", "IOS-3"])
        XCTAssertEqual(links.map(\.confidence), [.low, .high, .low])
    }

    func testInfersOnlyUnambiguousSiteFromConversation() {
        let thread = ChatThread(id: "1", title: "Fix IOS-123", preview: "", workingDirectory: "", createdAt: .distantPast, updatedAt: .distantPast, isArchived: false)
        let message = ChatMessage(id: "1", role: .user, text: "See https://jira.example/browse/IOS-456")
        let links = WorkLinkDetector.detect(thread: thread, messages: [message])
        XCTAssertEqual(links.map(\.reference.key), ["IOS-123", "IOS-456"])
        let other = ChatMessage(id: "2", role: .user, text: "https://other.example/browse/IOS-789")
        XCTAssertEqual(WorkLinkDetector.detect(thread: thread, messages: [message, other]).map(\.reference.key), ["IOS-456", "IOS-789"])
    }

    func testLabeledJiraLinksArePrioritizedAndInferSite() {
        let links = WorkLinkDetector.detectPullRequest(title: "Fix IOS-10", branch: "feature/IOS-10", body: "* **Jira**: [Issue](https://jira.example/browse/IOS-11?view=detail)\nMentions GPT-6")
        XCTAssertEqual(links.map(\.reference.key), ["IOS-11", "IOS-10", "GPT-6"])
        XCTAssertEqual(links.map(\.confidence), [.high, .high, .low])
    }

    func testRejectsURLsWithExtraPathsDuringDetection() {
        let links = WorkLinkDetector.detect(inPullRequestBody: "https://jira.example/browse/IOS-7/extra https://github.com/owner/repo/pull/12/files")
        XCTAssertTrue(links.isEmpty)
    }

    func testJiraURLDoesNotRequireKnownSite() {
        let links = WorkLinkDetector.detect(inPullRequestBody: "https://jira.example/browse/IOS-7", jiraSite: nil)
        XCTAssertEqual(links.map(\.reference.key), ["IOS-7"])
    }
}
