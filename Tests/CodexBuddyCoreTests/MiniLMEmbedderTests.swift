import Foundation
import Testing
@testable import CodexBuddyCore

@Suite("Local MiniLM embeddings", .serialized)
struct MiniLMEmbedderTests {
    @Test("An empty batch does not prepare or download a model")
    func emptyBatch() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let embedder = MiniLMEmbedder(modelDirectory: directory)
        #expect(try await embedder.embed([]).isEmpty)
        #expect(!FileManager.default.fileExists(atPath: directory.path))
    }

    @Test("An explicitly selected model folder never triggers a download")
    func offlineFolder() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let files = MiniLMModelFiles(directory: directory)
        await #expect(throws: MiniLMFailure.self) { try await files.prepare() }
        #expect(!FileManager.default.fileExists(atPath: directory.path))
    }

    @Test("Corrupt cached weights are rejected before model loading")
    func rejectsCorruptWeights() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        for name in MiniLMModelFiles.requiredFiles {
            try Data("{}".utf8).write(to: directory.appendingPathComponent(name))
        }
        await #expect(throws: MiniLMFailure.self) { try await MiniLMModelFiles(directory: directory).prepare() }
    }

    @Test("Cached MiniLM ranks paraphrases locally and produces normalized vectors", .enabled(if: ProcessInfo.processInfo.environment["CODEX_BUDDY_MODEL_DIR"] != nil))
    func semanticRanking() async throws {
        let path = try #require(ProcessInfo.processInfo.environment["CODEX_BUDDY_MODEL_DIR"])
        let embedder = MiniLMEmbedder(modelDirectory: URL(fileURLWithPath: path, isDirectory: true))
        let model = try await embedder.modelInfo()
        #expect(model.dimension == 384)
        let documents = [
            "Route application audio to different output devices. Play music through speakers and meetings through headphones.",
            "Correct spelling mistakes automatically while typing. Preserve deliberate names and low-confidence words.",
            "Organize Codex conversations with tags and collections. Search old discussions and reopen them quickly.",
            "Cancel unfinished background tasks when a view disappears. Prevent late responses from changing a closed screen.",
            "Save edits locally when offline, then synchronize changes after the internet connection returns."
        ]
        let queries = [
            "How can I direct a program's sound into my headphones?",
            "Automatically repair mistyped words while writing",
            "Find and categorize my past discussions",
            "Stop unfinished background jobs when leaving a screen",
            "Save edits when the network is unavailable and upload them later"
        ]
        let vectors = try await embedder.embed(documents + queries)
        for vector in vectors {
            #expect(vector.count == 384)
            #expect(vector.allSatisfy { $0.isFinite })
            #expect(abs(vector.reduce(0) { $0 + $1 * $1 } - 1) < 0.001)
        }
        for index in queries.indices {
            let query = vectors[documents.count + index]
            let scores = vectors.prefix(documents.count).map { document in zip(query, document).reduce(Float.zero) { $0 + $1.0 * $1.1 } }
            #expect(scores.indices.max(by: { scores[$0] < scores[$1] }) == index)
            print("MiniLM fixture \(index + 1): \(scores)")
        }
        let start = ContinuousClock.now
        let unrelated = try await embedder.embed(["Bake banana bread with walnuts and cinnamon"])[0]
        print("MiniLM warm query: \(start.duration(to: .now))")
        let unrelatedScores = vectors.prefix(documents.count).map { document in
            zip(unrelated, document).reduce(Float.zero) { $0 + $1.0 * $1.1 }
        }
        #expect(unrelatedScores.allSatisfy { $0 < 0.4 })
        print("MiniLM unrelated scores: \(unrelatedScores)")
        let titles = ["Audio output routing", "Automatic spelling correction", "Organizing chat history", "Cancellation of background tasks", "Offline synchronization"]
        let titleVectors = try await embedder.embed(titles)
        for index in queries.indices {
            let query = vectors[documents.count + index]
            let scores = titleVectors.map { title in zip(query, title).reduce(Float.zero) { $0 + $1.0 * $1.1 } }
            #expect(scores.indices.max(by: { scores[$0] < scores[$1] }) == index)
        }

        for query in queries {
            let start = ContinuousClock.now
            _ = try await embedder.embed([query])
            print("MiniLM repeated query: \(start.duration(to: .now))")
        }
        let single = try await embedder.embed([documents[0]])[0]
        #expect(zip(single, vectors[0]).allSatisfy { abs($0 - $1) < 0.0001 })
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let search = SemanticSearch(index: try SemanticIndex(url: directory.appendingPathComponent("semantic.sqlite")), embedder: embedder)
        let threads = titles.indices.map { index in
            ChatThread(id: "fixture-\(index)", title: index == 3 ? "Implementation notes" : titles[index], preview: "", workingDirectory: "/tmp", createdAt: Date(), updatedAt: Date(), isArchived: false)
        }
        for index in threads.indices {
            let text = index == 3 ? String(repeating: "We discussed the project milestones and meeting schedule. ", count: 8) + documents[index] : documents[index]
            try await search.index(thread: threads[index], messages: [ChatMessage(id: "body", role: .assistant, text: text)])
        }
        let found = try await search.search(query: queries[3], keywordResults: [], threads: threads)
        #expect(found.first?.id == threads[3].id)
        #expect(found.first?.matchKind == .content)
        #expect(found.first?.excerpt.contains("background tasks") == true)
        await #expect(throws: MiniLMFailure.self) {
            try await embedder.embed([String(repeating: "hello ", count: 300)])
        }
    }
}
