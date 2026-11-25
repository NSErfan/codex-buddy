import CodexBuddyCore
import Foundation
import Testing
@testable import CodexBuddyPlugin

@Suite("Codex Buddy plugin")
struct MCPServerTests {
    @Test("Sidebar discovery includes a self-contained icon on the entrypoint and server")
    func entrypointIcon() async throws {
        let fixture = try await Fixture()
        defer { fixture.remove() }
        let initialization = try await fixture.request("initialize")
        let server = try #require((initialization["result"] as? [String: Any])?["serverInfo"] as? [String: Any])
        let serverIcons = try #require(server["icons"] as? [[String: Any]])
        let listing = try await fixture.request("tools/list")
        let tools = try #require((listing["result"] as? [String: Any])?["tools"] as? [[String: Any]])
        let entry = try #require(tools.first { $0["name"] as? String == "buddy_library" })
        let icon = try #require((entry["icons"] as? [[String: Any]])?.first)
        let source = try #require(icon["src"] as? String)
        let prefix = "data:image/svg+xml;base64,"
        #expect(source.hasPrefix(prefix))
        #expect(icon["mimeType"] as? String == "image/svg+xml")
        #expect(icon["sizes"] as? [String] == ["any"])
        #expect(serverIcons.first?["src"] as? String == source)
        let data = try #require(Data(base64Encoded: String(source.dropFirst(prefix.count))))
        let svg = try #require(String(data: data, encoding: .utf8))
        #expect(svg.hasPrefix("<svg "))
        #expect(svg.contains("</svg>"))
    }

    @Test("The sidebar entry and app-only tools are discoverable")
    func discovery() async throws {
        let fixture = try await Fixture()
        defer { fixture.remove() }
        let initialization = try await fixture.request("initialize")
        #expect((initialization["result"] as? [String: Any])?["protocolVersion"] as? String == "2025-11-25")

        let listing = try await fixture.request("tools/list")
        let result = try #require(listing["result"] as? [String: Any])
        let tools = try #require(result["tools"] as? [[String: Any]])
        let entry = try #require(tools.first { $0["name"] as? String == "buddy_library" })
        let metadata = try #require(entry["_meta"] as? [String: Any])
        let ui = try #require(metadata["ui"] as? [String: Any])
        let openAI = try #require(metadata["openai/ui"] as? [String: Any])
        #expect(ui["resourceUri"] as? String == PluginResource.uri)
        #expect(ui["visibility"] as? [String] == ["app"])
        #expect((openAI["entrypoints"] as? [[String: String]])?.first?["type"] == "global")
        #expect(tools.allSatisfy { (($0["_meta"] as? [String: Any])?["ui"] as? [String: Any])?["visibility"] as? [String] == ["app"] })
        let delete = try #require(tools.first { $0["name"] as? String == "buddy_delete_chat" })
        #expect((delete["annotations"] as? [String: Any])?["destructiveHint"] as? Bool == true)

        let resource = try await fixture.request("resources/read", params: ["uri": PluginResource.uri])
        let contents = try #require((resource["result"] as? [String: Any])?["contents"] as? [[String: Any]])
        #expect((contents.first?["text"] as? String)?.contains("Search chats and messages") == true)
    }

    @Test("Cached entrypoint metadata can still read the updated view", arguments: ["ui://codex-buddy/library", "ui://codex-buddy/library/0.1.15", "ui://codex-buddy/library/0.1.16", "ui://codex-buddy/library/0.1.17", "ui://codex-buddy/library/0.1.18", "ui://codex-buddy/library/0.1.19", "ui://codex-buddy/library/0.1.20"])
    func legacyResource(uri: String) async throws {
        let fixture = try await Fixture()
        defer { fixture.remove() }
        let response = try await fixture.request("resources/read", params: ["uri": uri])
        let contents = try #require((response["result"] as? [String: Any])?["contents"] as? [[String: Any]])
        #expect(contents.first?["uri"] as? String == uri)
        let html = try #require(contents.first?["text"] as? String)
        #expect(html.contains("id=\"selection-toggle\""))
        #expect(html.contains("function handleThreadClick"))
    }

    @Test("Search uses the existing index and applies sort and archive filters")
    func search() async throws {
        let fixture = try await Fixture()
        defer { fixture.remove() }
        let matches = try await fixture.call("buddy_search", arguments: ["query": "routing", "mode": "keyword", "sort": "createdAt", "direction": "ascending"])
        let sections = try #require(matches["sections"] as? [[String: Any]])
        let results = try #require(sections.first?["results"] as? [[String: Any]])
        #expect(results.compactMap { $0["title"] as? String } == ["Earlier chat", "Later chat"])
        #expect(matches["count"] as? Int == 2)

        let archived = try await fixture.call("buddy_search", arguments: ["query": "routing", "mode": "keyword", "filter": "archived"])
        let archivedSections = try #require(archived["sections"] as? [[String: Any]])
        let archivedResults = try #require(archivedSections.first?["results"] as? [[String: Any]])
        #expect(archivedResults.compactMap { $0["title"] as? String } == ["Archived chat"])
    }

    @Test("Every grouping exposes model settings and date labels to the plugin view", arguments: ["none", "folder", "project", "day"])
    func rowMetadata(grouping: String) async throws {
        let fixture = try await Fixture()
        defer { fixture.remove() }
        let matches = try await fixture.call("buddy_search", arguments: ["grouping": grouping, "mode": "keyword"])
        let sections = try #require(matches["sections"] as? [[String: Any]])
        let results = try #require(sections.first?["results"] as? [[String: Any]])
        let first = try #require(results.first)
        #expect(first["modelConfiguration"] as? String == "gpt-6.1-terra · High")
        #expect(first["modelName"] as? String == "gpt-6.1-terra")
        #expect(first["reasoningEffortName"] as? String == "High")
        let createdDate = Date(timeIntervalSince1970: try #require(first["createdAt"] as? Double))
        let updatedDate = Date(timeIntervalSince1970: try #require(first["updatedAt"] as? Double))
        var labels = DayLabelFormatter()
        #expect(first["createdDateLabel"] as? String == labels.label(for: createdDate))
        #expect(first["updatedDateLabel"] as? String == labels.label(for: updatedDate))
        #expect(first["createdDateLabel"] as? String != first["updatedDateLabel"] as? String)
        if grouping == "day" {
            #expect(first["projectName"] as? String == "project")
            #expect(sections.first?["title"] as? String == first["updatedDateLabel"] as? String)
        }
    }

    @Test("Archiving and restoring a chat updates the filters and preserves its labels")
    func archiveAndRestore() async throws {
        let fixture = try await Fixture()
        defer { fixture.remove() }
        let id = "00000000-0000-0000-0000-000000000001"
        _ = try await fixture.call("buddy_create_label", arguments: ["name": "Keep", "kind": "tag"])
        let status = try await fixture.call("buddy_status", arguments: [:])
        let tags = try #require(status["tags"] as? [[String: Any]])
        let tag = try #require(tags.first?["id"] as? String)
        _ = try await fixture.call("buddy_set_label", arguments: ["id": tag, "threadID": id, "included": true])

        _ = try await fixture.call("buddy_set_archived", arguments: ["threadID": id, "archived": true])
        let archived = try await fixture.call("buddy_search", arguments: ["query": "Earlier", "mode": "keyword", "filter": "archived"])
        #expect(archived["count"] as? Int == 1)
        let details = try await fixture.call("buddy_details", arguments: ["threadID": id])
        #expect((details["tags"] as? [[String: Any]])?.first?["name"] as? String == "Keep")
        _ = try await fixture.call("buddy_set_archived", arguments: ["threadID": id, "archived": false])
        let active = try await fixture.call("buddy_search", arguments: ["query": "Earlier", "mode": "keyword", "filter": "all"])
        #expect(active["count"] as? Int == 1)
    }

    @Test("Deleting a chat removes it from Codex and Buddy’s searchable cache")
    func deleteChat() async throws {
        let fixture = try await Fixture()
        defer { fixture.remove() }
        let id = "00000000-0000-0000-0000-000000000001"
        _ = try await fixture.call("buddy_delete_chat", arguments: ["threadID": id])
        let matches = try await fixture.call("buddy_search", arguments: ["query": "Earlier", "mode": "keyword"])
        #expect(matches["count"] as? Int == 0)
        let details = try await fixture.call("buddy_details", arguments: ["threadID": id])
        #expect((details["messages"] as? [[String: Any]])?.isEmpty == true)
        #expect(await fixture.source.contains(id) == false)
    }

    @Test("A rejected Codex action leaves the cached chat intact")
    func failedChatAction() async throws {
        let fixture = try await Fixture(failChanges: true)
        defer { fixture.remove() }
        let id = "00000000-0000-0000-0000-000000000001"
        let response = try await fixture.request("tools/call", params: ["name": "buddy_delete_chat", "arguments": ["threadID": id]])
        #expect((response["result"] as? [String: Any])?["isError"] as? Bool == true)
        let matches = try await fixture.call("buddy_search", arguments: ["query": "Earlier", "mode": "keyword"])
        #expect(matches["count"] as? Int == 1)
    }

    @Test("A change during a refresh is reconciled after the older listing", arguments: ["archive", "delete"])
    func changeDuringRefresh(action: String) async throws {
        let fixture = try await Fixture()
        defer { fixture.remove() }
        let id = "00000000-0000-0000-0000-000000000001"
        await fixture.source.blockNextListing()
        _ = try await fixture.call("buddy_library", arguments: [:])
        await fixture.source.waitForBlockedListing()
        if action == "archive" {
            _ = try await fixture.call("buddy_set_archived", arguments: ["threadID": id, "archived": true])
        } else {
            _ = try await fixture.call("buddy_delete_chat", arguments: ["threadID": id])
        }
        await fixture.source.releaseListing()
        var refreshing = true
        for _ in 0..<200 {
            let status = try await fixture.call("buddy_status", arguments: [:])
            refreshing = status["refreshing"] as? Bool == true
            if !refreshing { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(!refreshing)
        let active = try await fixture.call("buddy_search", arguments: ["query": "Earlier", "mode": "keyword", "filter": "all"])
        let archived = try await fixture.call("buddy_search", arguments: ["query": "Earlier", "mode": "keyword", "filter": "archived"])
        #expect(active["count"] as? Int == 0)
        #expect(archived["count"] as? Int == (action == "archive" ? 1 : 0))
    }

    @Test("A meaning-search failure still returns keyword matches")
    func meaningSearchFallback() async throws {
        let fixture = try await Fixture(embedder: FailingEmbedder())
        defer { fixture.remove() }
        _ = try await fixture.call("buddy_library", arguments: [:])
        var ready = false
        for _ in 0..<100 {
            let status = try await fixture.call("buddy_status", arguments: [:])
            if status["semanticReady"] as? Bool == true { ready = true; break }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(ready)
        let matches = try await fixture.call("buddy_search", arguments: ["query": "Earlier", "mode": "smart"])
        #expect(matches["count"] as? Int == 1)
        let details = try await fixture.call("buddy_details", arguments: [
            "threadID": "00000000-0000-0000-0000-000000000001", "query": "Earlier", "mode": "smart"
        ])
        #expect((details["messages"] as? [[String: String]])?.first?["text"] == "audio routing")
        #expect(details["matchError"] as? String != nil)
    }

    @Test("Conversation previews include related passages only when Smart search is requested")
    func detailPassages() async throws {
        let fixture = try await Fixture()
        defer { fixture.remove() }
        _ = try await fixture.call("buddy_library", arguments: [:])
        var indexed = false
        for _ in 0..<100 {
            let status = try await fixture.call("buddy_status", arguments: [:])
            if status["semanticReady"] as? Bool == true, status["indexingSemantics"] as? Bool == false {
                indexed = true
                break
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(indexed)
        let id = "00000000-0000-0000-0000-000000000001"
        let details = try await fixture.call("buddy_details", arguments: ["threadID": id, "query": "sound", "mode": "smart"])
        let passages = try #require(details["relatedPassages"] as? [[String: String]])
        #expect(Set(passages.compactMap { $0["text"] }) == ["Earlier chat", "audio routing"])
        #expect((details["messages"] as? [[String: String]])?.first?["text"] == "audio routing")
        let keyword = try await fixture.call("buddy_details", arguments: ["threadID": id, "query": "routing", "mode": "keyword"])
        #expect(keyword["relatedPassages"] == nil)
        let legacy = try await fixture.call("buddy_details", arguments: ["threadID": id])
        #expect(legacy["relatedPassages"] == nil)
    }

    private struct Fixture {
        let directory: URL
        let server: MCPServer
        let source: Source

        init(embedder: any TextEmbedder = Embedder(), failChanges: Bool = false) async throws {
            directory = FileManager.default.temporaryDirectory.appendingPathComponent("CodexBuddyPluginTests-\(UUID().uuidString)")
            let threads = [
                Self.thread("00000000-0000-0000-0000-000000000001", "Earlier chat", 1),
                Self.thread("00000000-0000-0000-0000-000000000002", "Later chat", 2),
                Self.thread("00000000-0000-0000-0000-000000000003", "Archived chat", 3, archived: true)
            ]
            let database = try LibraryDatabase(url: directory.appendingPathComponent("library.sqlite"))
            _ = try await database.synchronize(threads: threads)
            for thread in threads {
                try await database.index(messages: [ChatMessage(id: "m", role: .user, text: "audio routing")], for: thread)
            }
            source = Source(threads: threads, failChanges: failChanges)
            let library = try BuddyLibrary(directory: directory, source: source, embedder: embedder)
            server = try MCPServer(library: library)
        }

        func request(_ method: String, params: [String: Any] = [:]) async throws -> [String: Any] {
            let request: [String: Any] = ["jsonrpc": "2.0", "id": 1, "method": method, "params": params]
            let data = try JSONSerialization.data(withJSONObject: request)
            let response = try #require(await server.receive(String(decoding: data, as: UTF8.self)))
            return try #require(try JSONSerialization.jsonObject(with: Data(response.utf8)) as? [String: Any])
        }

        func call(_ name: String, arguments: [String: Any]) async throws -> [String: Any] {
            let response = try await request("tools/call", params: ["name": name, "arguments": arguments])
            let result = try #require(response["result"] as? [String: Any])
            return try #require(result["structuredContent"] as? [String: Any])
        }

        func remove() { try? FileManager.default.removeItem(at: directory) }

        private static func thread(_ id: String, _ title: String, _ date: TimeInterval, archived: Bool = false) -> ChatThread {
            ChatThread(id: id, title: title, preview: "", workingDirectory: "/tmp/project", createdAt: Date(timeIntervalSince1970: date), updatedAt: Date(timeIntervalSince1970: date + 86_400), isArchived: archived, model: "gpt-6.1-terra", reasoningEffort: "high")
        }

        actor Source: ThreadSource, ThreadManaging {
            private var values: [ChatThread]
            private let failChanges: Bool
            private var shouldBlockListing = false
            private var listingBlocked = false
            private var listingStarted: CheckedContinuation<Void, Never>?
            private var listingRelease: CheckedContinuation<Void, Never>?
            init(threads: [ChatThread], failChanges: Bool) { values = threads; self.failChanges = failChanges }
            func threads() async throws -> [ChatThread] {
                let snapshot = values
                if shouldBlockListing {
                    shouldBlockListing = false
                    listingBlocked = true
                    listingStarted?.resume()
                    listingStarted = nil
                    await withCheckedContinuation { listingRelease = $0 }
                    listingBlocked = false
                }
                return snapshot
            }
            func messages(for threadID: String) async throws -> [ChatMessage] { [ChatMessage(id: "m", role: .user, text: "audio routing")] }
            func setArchived(_ archived: Bool, threadID: String) async throws {
                guard !failChanges else { throw CocoaError(.fileWriteNoPermission) }
                guard let index = values.firstIndex(where: { $0.id == threadID }) else { throw CocoaError(.fileNoSuchFile) }
                values[index].isArchived = archived
            }
            func delete(threadID: String) async throws {
                guard !failChanges else { throw CocoaError(.fileWriteNoPermission) }
                values.removeAll { $0.id == threadID }
            }
            func contains(_ threadID: String) -> Bool { values.contains { $0.id == threadID } }
            func blockNextListing() { shouldBlockListing = true }
            func waitForBlockedListing() async {
                if listingBlocked { return }
                await withCheckedContinuation { listingStarted = $0 }
            }
            func releaseListing() { listingRelease?.resume(); listingRelease = nil }
        }

        private struct Embedder: TextEmbedder {
            func modelInfo() async throws -> EmbeddingModelInfo { EmbeddingModelInfo(id: "test", name: "Test", dimension: 2) }
            func embed(_ texts: [String]) async throws -> [[Float]] { texts.map { _ in [1, 0] } }
        }
    }

    private struct FailingEmbedder: TextEmbedder {
        func modelInfo() async throws -> EmbeddingModelInfo { EmbeddingModelInfo(id: "failing", name: "Failing", dimension: 2) }
        func embed(_ texts: [String]) async throws -> [[Float]] { throw CocoaError(.fileReadUnknown) }
    }
}
