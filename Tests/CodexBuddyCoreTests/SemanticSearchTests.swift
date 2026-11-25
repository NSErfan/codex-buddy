import Foundation
import Testing
@testable import CodexBuddyCore

@Suite("Semantic search")
struct SemanticSearchTests {
    @Test("Preview lookup returns every relevant passage in only the selected chat and reuses the search embedding")
    func relatedPassages() async throws {
        let fixture = try Fixture(vectors: [
            "per application sound": [1, 0], "Implementation notes": [0, 1],
            "Choose a different speaker for each app.": [1, 0],
            "Keep music on the headphones.": [0.8, 0.6],
            "Unrelated styling notes": [0, 1], "Another chat": [1, 0]
        ])
        defer { fixture.remove() }
        let selected = thread("selected", title: "Implementation notes")
        let other = thread("other", title: "Another chat")
        try await fixture.search.index(thread: selected, messages: [
            message("one", "Choose a different speaker for each app."),
            message("two", "Keep music on the headphones."),
            message("three", "Unrelated styling notes")
        ])
        try await fixture.search.index(thread: other, messages: [])
        _ = try await fixture.search.search(query: "per application sound", keywordResults: [], threads: [selected, other])
        let batches = await fixture.embedder.batches.count

        let passages = try await fixture.search.relatedPassages(query: "per application sound", threadID: selected.id)
        #expect(passages.map(\.text) == ["Choose a different speaker for each app.", "Keep music on the headphones."])
        #expect(passages.allSatisfy { $0.kind == .message })
        #expect(await fixture.embedder.batches.count == batches)
        #expect(try await fixture.search.relatedPassages(query: "per application sound", threadID: "missing").isEmpty)
    }

    @Test("Paraphrases find title and content passages after existing keyword results")
    func paraphrases() async throws {
        let fixture = try Fixture(vectors: [
            "per application sound": [1, 0], "Route audio separately": [1, 0],
            "Choose a different speaker for each app.": [0.9, 0.1]
        ])
        defer { fixture.remove() }
        let keyword = thread("keyword", title: "Exact keyword")
        let topic = thread("topic", title: "Route audio separately")
        let content = thread("content", title: "Implementation notes")
        for value in [keyword, topic] { try await fixture.search.index(thread: value, messages: []) }
        try await fixture.search.index(thread: content, messages: [message("body", "Choose a different speaker for each app.")])

        let results = try await fixture.search.search(query: "per application sound", keywordResults: [ThreadSearchResult(thread: keyword, excerpt: "Original highlighted excerpt")], threads: [keyword, topic, content])
        #expect(results.map(\.id) == ["keyword", "topic", "content"])
        #expect(results.map(\.matchKind) == [.keyword, .topic, .content])
        #expect(results.map(\.excerpt) == ["Original highlighted excerpt", topic.title, "Choose a different speaker for each app."])
    }

    @Test("Unchanged fingerprints skip embedding and changed chats reuse identical passage text")
    func incrementalIndexing() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let value = thread("a", title: "Audio")
        let original = [message("a", "Keep this text"), message("b", "Remove this text")]
        try await fixture.search.index(thread: value, messages: original)
        #expect(await fixture.embedder.batches == [["Audio", "Keep this text", "Remove this text"]])
        try await fixture.search.index(thread: value, messages: original)
        #expect(await fixture.embedder.batches.count == 1)

        try await fixture.search.index(thread: value, messages: [message("changed-id", "Keep this text"), message("new", "Replacement text")])
        #expect(await fixture.embedder.batches == [["Audio", "Keep this text", "Remove this text"], ["Replacement text"]])
        let record = try #require(try await fixture.index.record(for: value.id, modelID: FakeEmbedder.model.id))
        #expect(record.passages.map(\.passage.text) == ["Audio", "Keep this text", "Replacement text"])
    }

    @Test("Allowed chat IDs apply equally to keyword and semantic candidates")
    func filtersBothSources() async throws {
        let fixture = try Fixture(vectors: ["query": [1, 0], "Allowed": [1, 0], "Archived": [1, 0]])
        defer { fixture.remove() }
        let allowed = thread("allowed", title: "Allowed")
        let archived = thread("archived", title: "Archived", archived: true)
        for value in [allowed, archived] { try await fixture.search.index(thread: value, messages: []) }
        let results = try await fixture.search.search(query: "query", keywordResults: [ThreadSearchResult(thread: archived, excerpt: "Hidden")], threads: [allowed])
        #expect(results.map(\.id) == [allowed.id])
    }

    @Test("Unprepared and quoted searches stay keyword-only without downloading or embedding")
    func explicitPreparationAndQuotes() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let value = thread("a", title: "Result")
        let keywords = [ThreadSearchResult(thread: value, excerpt: "Exact match")]
        #expect(try await fixture.search.search(query: "query", keywordResults: keywords, threads: [value]) == keywords)
        #expect(try await fixture.search.relatedPassages(query: "query", threadID: value.id).isEmpty)
        #expect(await fixture.embedder.preparationCount == 0)
        #expect(await fixture.embedder.batches.isEmpty)
        _ = try await fixture.search.prepare()
        _ = try await fixture.search.prepare()
        for query in ["\"exact phrase\"", "prefix \"exact phrase\"", "\"unfinished"] {
            #expect(try await fixture.search.search(query: query, keywordResults: keywords, threads: [value]) == keywords)
            #expect(try await fixture.search.relatedPassages(query: query, threadID: value.id).isEmpty)
        }
        #expect(await fixture.embedder.preparationCount == 1)
        #expect(await fixture.embedder.batches.isEmpty)
    }

    @Test("Query embeddings use a ten-entry cache that is cleared with the index")
    func queryCacheAndInvalidation() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let value = thread("a", title: "Chat")
        try await fixture.search.index(thread: value, messages: [])
        for index in 0..<11 {
            _ = try await fixture.search.search(query: "query-\(index)", keywordResults: [], threads: [value])
        }
        #expect(await fixture.embedder.batches.count == 12)
        _ = try await fixture.search.search(query: "query-10", keywordResults: [], threads: [value])
        #expect(await fixture.embedder.batches.count == 12)
        _ = try await fixture.search.search(query: "query-0", keywordResults: [], threads: [value])
        #expect(await fixture.embedder.batches.count == 13)

        try await fixture.search.invalidate()
        #expect(try await fixture.index.indexedCount(modelID: FakeEmbedder.model.id, allowedThreadIDs: [value.id]) == 0)
        _ = try await fixture.search.search(query: "query-10", keywordResults: [], threads: [value])
        #expect(await fixture.embedder.batches.count == 14)
        #expect(await fixture.embedder.preparationCount == 1)
    }

    @Test("Indexing embeds at most sixteen distinct new texts per batch")
    func embeddingBatches() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let messages = (0..<37).map { message("\($0)", "Unique message \($0)") }
        try await fixture.search.index(thread: thread("a", title: "Unique message 0"), messages: messages)
        #expect(await fixture.embedder.batches.map(\.count) == [16, 16, 5])
        #expect(await fixture.embedder.batches.flatMap { $0 }.count == 37)
    }

    @Test("Ranking preserves lexical order, removes duplicates, and admits semantic scores at the threshold")
    func hybridOrdering() {
        let values = [thread("b", title: "B"), thread("a", title: "A"), thread("c", title: "C"), thread("low", title: "Low")]
        let keywords = [ThreadSearchResult(thread: values[0], excerpt: "first"), ThreadSearchResult(thread: values[1], excerpt: "second"), ThreadSearchResult(thread: values[0], excerpt: "duplicate")]
        let matches = [semantic("a", score: 1), semantic("c", score: 0.4), semantic("c", score: 0.8), semantic("low", score: 0.399), semantic("unknown", score: 1), semantic("low", score: .nan)]
        let results = HybridSearchRanker().rank(keywordResults: keywords, semanticMatches: matches, threads: values)
        #expect(results.map(\.id) == ["b", "a", "c"])
        #expect(results[0].excerpt == "first")
        #expect(results[1].excerpt == "second")
        #expect(results[2].matchKind == .content)
        #expect(HybridSearchRanker().rank(keywordResults: [], semanticMatches: [semantic("c", score: 0.4)], threads: values).map(\.id) == ["c"])
    }

    @Test("Keyword duplicates do not consume the semantic candidate limit")
    func additionalSemanticCandidates() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let lexical = (0..<30).map { thread("keyword-\($0)", title: "Exact \($0)") }
        let additional = thread("z-additional", title: "Related topic")
        for value in lexical + [additional] { try await fixture.search.index(thread: value, messages: []) }
        let keywords = lexical.map { ThreadSearchResult(thread: $0, excerpt: "Keyword excerpt") }
        let results = try await fixture.search.search(query: "related query", keywordResults: keywords, threads: lexical + [additional])
        #expect(results.count == 31)
        #expect(results.last?.id == additional.id)
        #expect(results.last?.matchKind == .topic)
    }

    @Test("Incomplete embedding output leaves the previous index untouched")
    func incompleteEmbeddingOutput() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let value = thread("a", title: "Keep")
        try await fixture.search.index(thread: value, messages: [])
        await fixture.embedder.setDropsLastVector(true)
        await #expect(throws: (any Error).self) {
            try await fixture.search.index(thread: value, messages: [message("new", "Not committed")])
        }
        #expect(try await fixture.index.record(for: value.id, modelID: FakeEmbedder.model.id)?.passages.map(\.passage.text) == ["Keep"])
    }

    @Test("Invalidation while embedding prevents an older operation from restoring deleted vectors")
    func invalidationDuringEmbedding() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let embedder = SuspendingEmbedder()
        let search = SemanticSearch(index: fixture.index, embedder: embedder)
        let operation = Task { try await search.index(thread: thread("a", title: "Hold"), messages: []) }
        await embedder.waitUntilSuspended()
        try await search.invalidate()
        await embedder.release()
        await #expect(throws: CancellationError.self) { try await operation.value }
        #expect(try await fixture.index.record(for: "a", modelID: FakeEmbedder.model.id) == nil)
    }

    @Test("Removing a chat prevents in-flight indexing from restoring its passages")
    func removalDuringEmbedding() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let embedder = SuspendingEmbedder()
        let search = SemanticSearch(index: fixture.index, embedder: embedder)
        let thread = thread("a", title: "Hold")
        let operation = Task { try await search.index(thread: thread, messages: []) }
        await embedder.waitUntilSuspended()
        try await search.remove(threadID: thread.id)
        await embedder.release()
        await #expect(throws: CancellationError.self) { try await operation.value }
        try await search.index(thread: thread, messages: [])
        #expect(try await fixture.index.record(for: thread.id, modelID: FakeEmbedder.model.id) == nil)
    }

    @Test("A slow older update cannot overwrite a newer version of the same chat")
    func reversedUpdates() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let embedder = SuspendingEmbedder()
        let search = SemanticSearch(index: fixture.index, embedder: embedder)
        let older = Task { try await search.index(thread: thread("a", title: "Hold"), messages: []) }
        await embedder.waitUntilSuspended()
        try await search.index(thread: thread("a", title: "New version"), messages: [])
        await embedder.release()
        await #expect(throws: CancellationError.self) { try await older.value }
        #expect(try await fixture.index.record(for: "a", modelID: FakeEmbedder.model.id)?.passages.map(\.passage.text) == ["New version"])
    }

    private func thread(_ id: String, title: String, archived: Bool = false) -> ChatThread {
        ChatThread(id: id, title: title, preview: "", workingDirectory: "", createdAt: .distantPast, updatedAt: .distantPast, isArchived: archived)
    }

    private func message(_ id: String, _ text: String) -> ChatMessage {
        ChatMessage(id: id, role: .user, text: text)
    }

    private func semantic(_ id: String, score: Double) -> SemanticMatch {
        SemanticMatch(threadID: id, passage: SearchPassage(id: "passage", text: "Actual source text", kind: .message), score: score)
    }

    private struct Fixture {
        let directory: URL
        let index: SemanticIndex
        let embedder: FakeEmbedder
        let search: SemanticSearch

        init(vectors: [String: [Float]] = [:]) throws {
            directory = FileManager.default.temporaryDirectory.appendingPathComponent("CodexBuddySearchTests-\(UUID().uuidString)")
            index = try SemanticIndex(url: directory.appendingPathComponent("semantic.sqlite"))
            embedder = FakeEmbedder(vectors: vectors)
            search = SemanticSearch(index: index, embedder: embedder)
        }

        func remove() { try? FileManager.default.removeItem(at: directory) }
    }

    private actor FakeEmbedder: TextEmbedder {
        static let model = EmbeddingModelInfo(id: "fake-model", name: "Fake", dimension: 2)
        let vectors: [String: [Float]]
        var batches: [[String]] = []
        var preparationCount = 0
        var dropsLastVector = false

        init(vectors: [String: [Float]]) { self.vectors = vectors }

        func modelInfo() -> EmbeddingModelInfo {
            preparationCount += 1
            return Self.model
        }

        func embed(_ texts: [String]) -> [[Float]] {
            batches.append(texts)
            let result = texts.map { vectors[$0] ?? [0, 1] }
            return dropsLastVector ? Array(result.dropLast()) : result
        }

        func setDropsLastVector(_ value: Bool) { dropsLastVector = value }
    }

    private actor SuspendingEmbedder: TextEmbedder {
        private var suspended: CheckedContinuation<Void, Never>?
        private var observer: CheckedContinuation<Void, Never>?

        func modelInfo() -> EmbeddingModelInfo { FakeEmbedder.model }

        func embed(_ texts: [String]) async -> [[Float]] {
            if texts.contains("Hold") {
                await withCheckedContinuation { continuation in
                    suspended = continuation
                    observer?.resume()
                    observer = nil
                }
            }
            return texts.map { _ in [1, 0] }
        }

        func waitUntilSuspended() async {
            if suspended != nil { return }
            await withCheckedContinuation { observer = $0 }
        }

        func release() {
            suspended?.resume()
            suspended = nil
        }
    }
}
