import CodexBuddyCore
import Foundation
import Testing
@testable import CodexBuddyPlugin

struct MCPWorkTests {
    @Test func deletingChatRejectsConcurrentWorkEdits() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let id = "00000000-0000-0000-0000-000000000001"
        let thread = ChatThread(id: id, title: "Chat", preview: "", workingDirectory: "", createdAt: .distantPast, updatedAt: .distantPast, isArchived: false)
        let database = try LibraryDatabase(url: directory.appendingPathComponent("library.sqlite"))
        _ = try await database.synchronize(threads: [thread])
        let source = BlockingDeleteSource()
        let library = try BuddyLibrary(directory: directory, source: source, embedder: WorkTestEmbedder(), workProvider: WorkTestProvider())
        let deletion = Task { try await library.delete(threadID: id) }
        await source.waitUntilStarted()
        let edit: [String: Any] = ["threadID": id, "jiraMode": "none", "pullRequestMode": "none"]
        await #expect(throws: (any Error).self) { try await library.setWork(edit) }
        await source.release()
        try await deletion.value
        await #expect(throws: (any Error).self) { try await library.setWork(edit) }
        for _ in 0..<500 {
            let status = try await library.status()
            if status["refreshing"] as? Bool == false { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        await library.shutdown()
        try FileManager.default.removeItem(at: directory)
    }

    @Test func workToolsExposeSchemaAndPreserveSelectionAfterInvalidInput() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let id = "00000000-0000-0000-0000-000000000001"
        let thread = ChatThread(id: id, title: "Chat", preview: "", workingDirectory: "", createdAt: .distantPast, updatedAt: .distantPast, isArchived: false)
        let database = try LibraryDatabase(url: directory.appendingPathComponent("library.sqlite"))
        _ = try await database.synchronize(threads: [thread])
        let library = try BuddyLibrary(directory: directory, source: WorkTestSource(), embedder: WorkTestEmbedder(), workProvider: WorkTestProvider())
        let server = try MCPServer(library: library)

        let listing = try await request("tools/list", server: server)
        let tools = try #require((listing["result"] as? [String: Any])?["tools"] as? [[String: Any]])
        let edit = try #require(tools.first { $0["name"] as? String == "buddy_set_work" })
        let schema = try #require(edit["inputSchema"] as? [String: Any])
        let required = try #require(schema["required"] as? [String])
        #expect(Set(required).isSuperset(of: ["threadID", "jiraMode", "pullRequestMode"]))

        let valid: [String: Any] = ["threadID": id, "jiraMode": "manual", "jiraValue": "https://jira.test/browse/IOS-7", "pullRequestMode": "none"]
        let saved = try await call("buddy_set_work", valid, server: server)
        #expect(saved["isError"] as? Bool != true)
        let initial = try #require((saved["structuredContent"] as? [String: Any])?["work"] as? [String: Any])
        #expect(initial["jiraMode"] as? String == "manual")
        #expect(initial["pullRequestMode"] as? String == "none")
        #expect(initial["jiraValue"] as? String == "https://jira.test/browse/IOS-7")

        let invalid: [String: Any] = ["threadID": id, "jiraMode": "none", "pullRequestMode": "manual", "pullRequestValue": "https://github.com/owner/repo/pull/0"]
        let rejected = try await call("buddy_set_work", invalid, server: server)
        #expect(rejected["isError"] as? Bool == true)
        var final: [String: Any]?
        for _ in 0..<500 {
            let response = try await call("buddy_work", ["threadIDs": [id]], server: server)
            let work = try #require((response["structuredContent"] as? [String: Any])?["work"] as? [String: Any])
            let snapshot = try #require(work[id] as? [String: Any])
            if snapshot["loading"] as? Bool == false { final = snapshot; break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let snapshot = try #require(final)
        #expect(snapshot["jiraMode"] as? String == "manual")
        #expect(snapshot["jiraValue"] as? String == "https://jira.test/browse/IOS-7")
        #expect(snapshot["pullRequestMode"] as? String == "none")
        let items = try #require(snapshot["jira"] as? [[String: Any]])
        #expect(items.first?["title"] as? String == "Test ticket")
        #expect(items.first?["source"] as? String == "manual")
        await server.shutdown()
        try FileManager.default.removeItem(at: directory)
    }

    private func request(_ method: String, server: MCPServer, params: [String: Any] = [:]) async throws -> [String: Any] {
        let data = try JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": 1, "method": method, "params": params])
        let response = try #require(await server.receive(String(decoding: data, as: UTF8.self)))
        return try #require(try JSONSerialization.jsonObject(with: Data(response.utf8)) as? [String: Any])
    }

    private func call(_ name: String, _ arguments: [String: Any], server: MCPServer) async throws -> [String: Any] {
        let response = try await request("tools/call", server: server, params: ["name": name, "arguments": arguments])
        return try #require(response["result"] as? [String: Any])
    }
}

private actor WorkTestSource: ThreadSource, ThreadManaging {
    func threads() async throws -> [ChatThread] { [] }
    func messages(for threadID: String) async throws -> [ChatMessage] { [] }
    func setArchived(_ archived: Bool, threadID: String) async throws { }
    func delete(threadID: String) async throws { }
}

private actor BlockingDeleteSource: ThreadSource, ThreadManaging {
    private var started = false
    private var onStart: CheckedContinuation<Void, Never>?
    private var onRelease: CheckedContinuation<Void, Never>?

    func threads() async throws -> [ChatThread] { [] }
    func messages(for threadID: String) async throws -> [ChatMessage] { [] }
    func setArchived(_ archived: Bool, threadID: String) async throws { }
    func delete(threadID: String) async throws {
        started = true
        onStart?.resume()
        onStart = nil
        await withCheckedContinuation { onRelease = $0 }
    }
    func waitUntilStarted() async {
        if started { return }
        await withCheckedContinuation { onStart = $0 }
    }
    func release() { onRelease?.resume(); onRelease = nil }
}

private struct WorkTestEmbedder: TextEmbedder {
    func modelInfo() async throws -> EmbeddingModelInfo { EmbeddingModelInfo(id: "test", name: "Test", dimension: 2) }
    func embed(_ texts: [String]) async throws -> [[Float]] { texts.map { _ in [1, 0] } }
}

private struct WorkTestProvider: WorkMetadataProviding {
    func metadata(for reference: WorkReference) async throws -> WorkMetadata {
        WorkMetadata(reference: reference, title: "Test ticket", status: "Open", statusCategory: "open")
    }
}
