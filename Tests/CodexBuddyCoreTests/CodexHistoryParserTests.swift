import XCTest
@testable import CodexBuddyCore

final class CodexHistoryParserTests: XCTestCase {
    private let threadID = "01a1b117-ab82-7930-8143-6a1faeeebb5b"

    func testThreadNameDatesAndArchiveState() throws {
        let result: [String: Any] = ["data": [[
            "id": threadID,
            "name": "  Search chats  \n",
            "preview": "A longer original request",
            "cwd": "/Users/example/My Project",
            "projectId": "project-123",
            "model": "gpt-6.1-terra",
            "reasoningEffort": "xhigh",
            "createdAt": 1_700_000_000,
            "updatedAt": 1_700_000_123
        ]]]

        let thread = try XCTUnwrap(CodexHistoryParser.threads(from: result, archived: true).first)

        XCTAssertEqual(thread.id, threadID)
        XCTAssertEqual(thread.title, "Search chats")
        XCTAssertEqual(thread.preview, "A longer original request")
        XCTAssertEqual(thread.workingDirectory, "/Users/example/My Project")
        XCTAssertEqual(thread.projectID, "project-123")
        XCTAssertTrue(thread.isProjectAssignmentKnown)
        XCTAssertEqual(thread.model, "gpt-6.1-terra")
        XCTAssertEqual(thread.reasoningEffort, "xhigh")
        XCTAssertEqual(thread.reasoningEffortDisplayName, "Extra High")
        XCTAssertEqual(thread.modelConfiguration, "gpt-6.1-terra · Extra High")
        XCTAssertEqual(thread.createdAt.timeIntervalSince1970, 1_700_000_000)
        XCTAssertEqual(thread.updatedAt.timeIntervalSince1970, 1_700_000_123)
        XCTAssertTrue(thread.isArchived)
    }

    func testUntitledThreadsUsePreviewThenPlaceholder() throws {
        let records: [[String: Any]] = [
            ["id": threadID, "name": " \n", "preview": "  Find café notes 🎵\nExtra detail", "createdAt": 123],
            ["id": "01a1b117-ab82-7930-8143-6a1faeeebb5c", "preview": "  ", "updatedAt": 456]
        ]

        let threads = try CodexHistoryParser.threads(from: ["data": records], archived: false)

        XCTAssertEqual(threads.map(\.title), ["Find café notes 🎵", "Untitled chat"])
        XCTAssertEqual(threads[0].updatedAt, threads[0].createdAt)
        XCTAssertEqual(threads[1].createdAt.timeIntervalSince1970, 456)
        XCTAssertFalse(threads[0].isArchived)
        XCTAssertNil(threads[0].projectID)
        XCTAssertFalse(threads[0].isProjectAssignmentKnown)
        XCTAssertNil(threads[0].modelConfiguration)
    }

    func testExplicitProjectlessAssignmentDiffersFromLegacyMissingField() throws {
        let records: [[String: Any]] = [
            ["id": threadID, "projectId": NSNull()],
            ["id": "01a1b117-ab82-7930-8143-6a1faeeebb5c"]
        ]
        let threads = try CodexHistoryParser.threads(from: ["data": records], archived: false)
        XCTAssertNil(threads[0].projectID)
        XCTAssertTrue(threads[0].isProjectAssignmentKnown)
        XCTAssertNil(threads[1].projectID)
        XCTAssertFalse(threads[1].isProjectAssignmentKnown)
    }

    func testRejectsInvalidThreadIDsAndMalformedList() throws {
        let result: [String: Any] = ["data": [
            ["id": "remote:chat", "name": "Cannot open as a local UUID"],
            ["id": "", "name": "Missing ID"],
            ["id": threadID, "name": "Valid"]
        ]]

        XCTAssertEqual(try CodexHistoryParser.threads(from: result, archived: false).map(\.id), [threadID])
        XCTAssertThrowsError(try CodexHistoryParser.threads(from: ["data": "unexpected"], archived: false))
    }

    func testExtractsOnlyUserAndAssistantTextWithoutChangingContent() {
        let items: [[String: Any]] = [
            ["id": "user-1", "type": "userMessage", "content": [
                ["type": "text", "text": "  Café 🎵\nLine two"],
                ["type": "image", "url": "https://example.test/private.png"],
                ["type": "text", "text": "中文 prompt  "]
            ]],
            ["id": "reasoning-1", "type": "reasoning", "text": "Do not index reasoning"],
            ["id": "tool-1", "type": "commandExecution", "text": "Do not index command output"],
            ["id": "tool-2", "type": "mcpToolCall", "text": "Do not index tools"],
            ["id": "assistant-1", "type": "agentMessage", "text": "Answer\n\n```swift\nlet x = 1\n```\n"]
        ]

        let messages = CodexHistoryParser.messages(from: items)

        XCTAssertEqual(messages.map(\.id), ["user-1", "assistant-1"])
        XCTAssertEqual(messages.map(\.role), [.user, .assistant])
        XCTAssertEqual(messages[0].text, "  Café 🎵\nLine two\n中文 prompt  ")
        XCTAssertEqual(messages[1].text, "Answer\n\n```swift\nlet x = 1\n```\n")
    }

    func testSkipsMalformedOrEmptyMessagesAndPreservesRepeatedMessages() {
        let items: [[String: Any]] = [
            ["type": "agentMessage", "text": "Missing required ID"],
            ["id": "empty", "type": "agentMessage", "text": " \n"],
            ["id": "image-only", "type": "userMessage", "content": [["type": "image", "url": "file.png"]]],
            ["id": "a", "type": "agentMessage", "text": "Try again"],
            ["id": "b", "type": "agentMessage", "text": "Try again"]
        ]

        XCTAssertEqual(CodexHistoryParser.messages(from: items).map(\.id), ["a", "b"])
    }
}
