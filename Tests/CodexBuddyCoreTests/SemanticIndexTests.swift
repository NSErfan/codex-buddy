import Foundation
import Testing
@testable import CodexBuddyCore

@Suite("Semantic index")
struct SemanticIndexTests {
    private let model = EmbeddingModelInfo(id: "fixture-v1", name: "Fixture", dimension: 2)

    @Test("Opening a current meaning index does not wait for another connection's write")
    func reopenDuringWrite() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try await fixture.index.replace(threadID: "a", fingerprint: "original", model: model, passages: [passage("p", .title, [1, 0])])
        let writer = try SQLiteConnection(url: fixture.url)
        try writer.execute("BEGIN IMMEDIATE")
        defer { try? writer.execute("ROLLBACK") }
        try writer.execute("UPDATE semantic_records SET fingerprint = 'updated' WHERE thread_id = 'a'")

        let reopened = try SemanticIndex(url: fixture.url)
        #expect(try await reopened.record(for: "a", modelID: model.id)?.fingerprint == "original")
        try writer.execute("COMMIT")
        #expect(try await reopened.record(for: "a", modelID: model.id)?.fingerprint == "updated")
    }

    @Test("Cosine ranking chooses the strongest title or message passage per chat")
    func bestPassagePerThread() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let index = fixture.index
        try await index.replace(threadID: "a", fingerprint: "a1", model: model, passages: [
            passage("title", .title, [0, 2]), passage("message", .message, [3, 0])
        ])
        try await index.replace(threadID: "b", fingerprint: "b1", model: model, passages: [passage("title", .title, [0.8, 0.6])])

        let matches = try await index.matches(vector: [10, 0], model: model, allowedThreadIDs: ["a", "b"])
        #expect(matches.map(\.threadID) == ["a", "b"])
        #expect(matches.first?.passage.id == "message")
        #expect(abs((matches.first?.score ?? 0) - 1) < 0.00001)
        #expect(abs((matches.last?.score ?? 0) - 0.8) < 0.00001)
        let passages = try await index.passageMatches(vector: [10, 0], model: model, threadID: "a")
        #expect(passages.map(\.passage.id) == ["message", "title"])
        #expect(passages.map(\.threadID) == ["a", "a"])
    }

    @Test("Allowed IDs enforce library filters and unavailable chats cannot leak into results")
    func allowedThreads() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        for id in ["active", "archived", "missing"] {
            try await fixture.index.replace(threadID: id, fingerprint: id, model: model, passages: [passage(id, .title, [1, 0])])
        }
        let matches = try await fixture.index.matches(vector: [1, 0], model: model, allowedThreadIDs: ["active"])
        #expect(matches.map(\.threadID) == ["active"])
        #expect(try await fixture.index.matches(vector: [1, 0], model: model, allowedThreadIDs: []).isEmpty)
        #expect(try await fixture.index.indexedCount(modelID: model.id, allowedThreadIDs: ["active", "unknown"]) == 1)
    }

    @Test("Normalized vectors, text, and fingerprints survive reopening")
    func persistence() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try await fixture.index.replace(threadID: "a", fingerprint: "content-sha", model: model, passages: [passage("p", .message, [3, 4], text: "音声 routing")])

        let reopened = try SemanticIndex(url: fixture.url)
        let record = try #require(try await reopened.record(for: "a", modelID: model.id))
        #expect(record.fingerprint == "content-sha")
        #expect(record.passages.first?.passage.text == "音声 routing")
        #expect(abs((record.passages.first?.vector[0] ?? 0) - 0.6) < 0.00001)
        #expect(abs((record.passages.first?.vector[1] ?? 0) - 0.8) < 0.00001)
    }

    @Test("Different model revisions and dimensions never share a comparison space")
    func modelCompatibility() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try await fixture.index.replace(threadID: "a", fingerprint: "v1", model: model, passages: [passage("p", .title, [1, 0])])
        let newer = EmbeddingModelInfo(id: "fixture-v2", name: "Newer", dimension: 2)
        let differentDimension = EmbeddingModelInfo(id: model.id, name: model.name, dimension: 3)
        #expect(try await fixture.index.record(for: "a", modelID: newer.id) == nil)
        #expect(try await fixture.index.matches(vector: [1, 0], model: newer, allowedThreadIDs: ["a"]).isEmpty)
        #expect(try await fixture.index.matches(vector: [1, 0, 0], model: differentDimension, allowedThreadIDs: ["a"]).isEmpty)
        #expect(try await fixture.index.passageMatches(vector: [1, 0], model: newer, threadID: "a").isEmpty)
        #expect(try await fixture.index.passageMatches(vector: [1, 0, 0], model: differentDimension, threadID: "a").isEmpty)
        try await fixture.index.replace(threadID: "a", fingerprint: "v2", model: newer, passages: [passage("p", .title, [1, 0])])
        #expect(try await fixture.index.record(for: "a", modelID: model.id) == nil)
        #expect(try await fixture.index.indexedCount(modelID: newer.id, allowedThreadIDs: ["a"]) == 1)
    }

    @Test("Invalid vectors reject replacement atomically and preserve the last usable record")
    func invalidVectors() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try await fixture.index.replace(threadID: "a", fingerprint: "valid", model: model, passages: [passage("p", .title, [1, 0])])
        for vector: [Float] in [[1], [0, 0], [.nan, 1], [.infinity, 1]] {
            await #expect(throws: (any Error).self) {
                try await fixture.index.replace(threadID: "a", fingerprint: "invalid", model: model, passages: [passage("p", .title, vector)])
            }
            #expect(try await fixture.index.record(for: "a", modelID: model.id)?.fingerprint == "valid")
        }
        await #expect(throws: (any Error).self) {
            try await fixture.index.matches(vector: [0, 0], model: model, allowedThreadIDs: ["a"])
        }
        await #expect(throws: (any Error).self) {
            try await fixture.index.replace(threadID: "a", fingerprint: "duplicates", model: model, passages: [passage("p", .title, [1, 0]), passage("p", .message, [0, 1])])
        }
        #expect(try await fixture.index.record(for: "a", modelID: model.id)?.fingerprint == "valid")
    }

    @Test("Corrupt stored passages invalidate their whole record so it can be rebuilt")
    func corruptedStorage() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try await fixture.index.replace(threadID: "a", fingerprint: "first", model: model, passages: [passage("one", .title, [1, 0]), passage("two", .message, [0, 1])])
        try await fixture.index.replace(threadID: "b", fingerprint: "second", model: model, passages: [passage("one", .title, [1, 0])])
        let connection = try SQLiteConnection(url: fixture.url)
        try connection.execute("UPDATE semantic_passages SET vector = ? WHERE thread_id = ? AND passage_id = ?", [.blob(Data([1, 2, 3])), .text("a"), .text("two")])
        let reopened = try SemanticIndex(url: fixture.url)
        #expect(try await reopened.record(for: "a", modelID: model.id) == nil)
        #expect(try await reopened.indexedCount(modelID: model.id, allowedThreadIDs: ["a", "b"]) == 1)
        #expect(try await reopened.matches(vector: [1, 0], model: model, allowedThreadIDs: ["a", "b"]).map(\.threadID) == ["b"])
    }

    @Test("Nonfinite and zero vectors on disk are ignored even when their byte counts are valid")
    func invalidStoredVectors() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        for id in ["nan", "zero"] {
            try await fixture.index.replace(threadID: id, fingerprint: id, model: model, passages: [passage("p", .title, [1, 0])])
        }
        let connection = try SQLiteConnection(url: fixture.url)
        try connection.execute("UPDATE semantic_passages SET vector = X'0000C07F0000803F' WHERE thread_id = 'nan'")
        try connection.execute("UPDATE semantic_passages SET vector = X'0000000000000000' WHERE thread_id = 'zero'")
        let reopened = try SemanticIndex(url: fixture.url)
        #expect(try await reopened.record(for: "nan", modelID: model.id) == nil)
        #expect(try await reopened.indexedCount(modelID: model.id, allowedThreadIDs: ["nan", "zero"]) == 0)
        #expect(try await reopened.matches(vector: [1, 0], model: model, allowedThreadIDs: ["nan", "zero"]).isEmpty)
    }

    @Test("Replacement removes stale passages and clears the in-memory ranking cache")
    func replacement() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try await fixture.index.replace(threadID: "a", fingerprint: "old", model: model, passages: [passage("old", .message, [1, 0])])
        #expect(try await fixture.index.matches(vector: [1, 0], model: model, allowedThreadIDs: ["a"]).first?.passage.id == "old")
        try await fixture.index.replace(threadID: "a", fingerprint: "new", model: model, passages: [passage("new", .message, [0, 1])])
        let matches = try await fixture.index.matches(vector: [1, 0], model: model, allowedThreadIDs: ["a"])
        #expect(matches.first?.passage.id == "new")
        #expect(matches.first?.score == 0)
        #expect(try await fixture.index.record(for: "a", modelID: model.id)?.passages.count == 1)
    }

    @Test("Changes from another connection invalidate the in-memory ranking cache")
    func externalReplacement() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let otherIndex = try SemanticIndex(url: fixture.url)
        try await fixture.index.replace(threadID: "a", fingerprint: "old", model: model, passages: [passage("old", .message, [1, 0])])
        #expect(try await fixture.index.matches(vector: [1, 0], model: model, allowedThreadIDs: ["a"]).first?.passage.id == "old")

        try await otherIndex.replace(threadID: "a", fingerprint: "new", model: model, passages: [passage("new", .message, [0, 1])])
        #expect(try await fixture.index.matches(vector: [1, 0], model: model, allowedThreadIDs: ["a"]).first?.passage.id == "new")
        #expect(try await fixture.index.record(for: "a", modelID: model.id)?.fingerprint == "new")
    }

    @Test("Invalidation clears persisted vectors and cached records")
    func invalidation() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try await fixture.index.replace(threadID: "a", fingerprint: "a", model: model, passages: [passage("p", .title, [1, 0])])
        #expect(try await fixture.index.indexedCount(modelID: model.id, allowedThreadIDs: ["a"]) == 1)
        try await fixture.index.invalidate()
        #expect(try await fixture.index.record(for: "a", modelID: model.id) == nil)
        #expect(try await fixture.index.matches(vector: [1, 0], model: model, allowedThreadIDs: ["a"]).isEmpty)
        let reopened = try SemanticIndex(url: fixture.url)
        #expect(try await reopened.indexedCount(modelID: model.id, allowedThreadIDs: ["a"]) == 0)
    }

    @Test("Ties are deterministic, prefer title passages, and respect result limits")
    func deterministicLimits() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        for id in ["z", "a"] {
            try await fixture.index.replace(threadID: id, fingerprint: id, model: model, passages: [passage("message", .message, [1, 0]), passage("title", .title, [1, 0])])
        }
        let matches = try await fixture.index.matches(vector: [1, 0], model: model, allowedThreadIDs: ["z", "a"], limit: 1)
        #expect(matches.map(\.threadID) == ["a"])
        #expect(matches.first?.passage.kind == .title)
        #expect(try await fixture.index.matches(vector: [1, 0], model: model, allowedThreadIDs: ["a"], limit: 0).isEmpty)
    }

    private func passage(_ id: String, _ kind: SearchPassage.Kind, _ vector: [Float], text: String = "Sample passage") -> EmbeddedPassage {
        EmbeddedPassage(passage: SearchPassage(id: id, text: text, kind: kind), vector: vector)
    }

    private struct Fixture {
        let directory: URL
        let url: URL
        let index: SemanticIndex

        init() throws {
            directory = FileManager.default.temporaryDirectory.appendingPathComponent("CodexBuddySemanticTests-\(UUID().uuidString)")
            url = directory.appendingPathComponent("semantic.sqlite")
            index = try SemanticIndex(url: url)
        }

        func remove() { try? FileManager.default.removeItem(at: directory) }
    }
}
