import Foundation

public actor SemanticSearch {
    private struct CachedQuery {
        let text: String
        let vector: [Float]
    }

    private struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { "Couldn’t search by meaning: \(message)" }
    }

    private let index: SemanticIndex
    private let embedder: any TextEmbedder
    private let chunker = ConversationChunker()
    private let ranker = HybridSearchRanker()
    private var model: EmbeddingModelInfo?
    private var queryCache: [CachedQuery] = []
    private var generation = UUID()
    private var indexingRequests: [String: UUID] = [:]
    private var removedThreadIDs: Set<String> = []
    private var lastMutation: Task<Void, Error>?

    public init(index: SemanticIndex, embedder: any TextEmbedder) {
        self.index = index
        self.embedder = embedder
    }

    public func prepare() async throws -> EmbeddingModelInfo {
        if let model { return model }
        let prepared = try await embedder.modelInfo()
        guard !prepared.id.isEmpty, prepared.dimension > 0 else {
            throw Failure(message: "The model did not report a valid identity and dimension.")
        }
        model = prepared
        return prepared
    }

    public func index(thread: ChatThread, messages: [ChatMessage]) async throws {
        guard !removedThreadIDs.contains(thread.id) else { return }
        let request = UUID()
        let generation = self.generation
        indexingRequests[thread.id] = request
        defer {
            if indexingRequests[thread.id] == request { indexingRequests[thread.id] = nil }
        }

        let model = try await prepare()
        let passages = chunker.passages(for: thread, messages: messages)
        let fingerprint = ConversationChunker.fingerprint(passages)
        _ = try? await lastMutation?.value
        try checkRequest(request, threadID: thread.id, generation: generation)
        let previous = try await index.record(for: thread.id, modelID: model.id)
        try checkRequest(request, threadID: thread.id, generation: generation)
        if previous?.fingerprint == fingerprint, previous?.passages.allSatisfy({ $0.vector.count == model.dimension }) == true { return }

        let embedded = try await embed(passages, reusing: previous?.passages ?? [], model: model, request: request, threadID: thread.id, generation: generation)
        try checkRequest(request, threadID: thread.id, generation: generation)
        let index = self.index
        try await enqueueMutation {
            try await index.replace(threadID: thread.id, fingerprint: fingerprint, model: model, passages: embedded)
        }.value
    }

    /// Searching never prepares or downloads a model; until prepared, only existing keyword results are returned.
    public func search(query: String, keywordResults: [ThreadSearchResult], threads: [ChatThread]) async throws -> [ThreadSearchResult] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let candidates = Set(threads.map(\.id)).subtracting(keywordResults.map(\.id))
        guard let model, !query.isEmpty, !query.contains("\""), !candidates.isEmpty else {
            return ranker.rank(keywordResults: keywordResults, semanticMatches: [], threads: threads)
        }
        let generation = self.generation
        let vector = try await queryVector(for: query, model: model, generation: generation)
        try checkGeneration(generation)
        let matches = try await index.matches(vector: vector, model: model, allowedThreadIDs: candidates)
        try checkGeneration(generation)
        return ranker.rank(keywordResults: keywordResults, semanticMatches: matches, threads: threads)
    }

    public func relatedPassages(query: String, threadID: String) async throws -> [SearchPassage] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let model, !query.isEmpty, !query.contains("\"") else { return [] }
        let generation = self.generation
        let vector = try await queryVector(for: query, model: model, generation: generation)
        try checkGeneration(generation)
        let matches = try await index.passageMatches(vector: vector, model: model, threadID: threadID)
        try checkGeneration(generation)
        return ranker.passages(from: matches)
    }

    public func invalidate() async throws {
        generation = UUID()
        indexingRequests.removeAll()
        queryCache.removeAll()
        let index = self.index
        try await enqueueMutation { try await index.invalidate() }.value
    }

    public func remove(threadID: String) async throws {
        removedThreadIDs.insert(threadID)
        indexingRequests[threadID] = nil
        let index = self.index
        try await enqueueMutation { try await index.remove(threadID: threadID) }.value
    }

    private func embed(_ passages: [SearchPassage], reusing previous: [EmbeddedPassage], model: EmbeddingModelInfo, request: UUID, threadID: String, generation: UUID) async throws -> [EmbeddedPassage] {
        var vectors = Dictionary(previous.filter { $0.vector.count == model.dimension }.map { ($0.passage.text, $0.vector) }, uniquingKeysWith: { first, _ in first })
        var requested = Set(vectors.keys)
        let missing = passages.map(\.text).filter { requested.insert($0).inserted }
        for start in stride(from: 0, to: missing.count, by: 16) {
            try checkRequest(request, threadID: threadID, generation: generation)
            let texts = Array(missing[start..<min(start + 16, missing.count)])
            let embeddings = try await embedder.embed(texts)
            try checkRequest(request, threadID: threadID, generation: generation)
            try validate(embeddings, textCount: texts.count, model: model)
            for (text, vector) in zip(texts, embeddings) { vectors[text] = vector }
        }
        return try passages.map { passage in
            guard let vector = vectors[passage.text] else { throw Failure(message: "A passage could not be embedded.") }
            return EmbeddedPassage(passage: passage, vector: vector)
        }
    }

    private func queryVector(for query: String, model: EmbeddingModelInfo, generation: UUID) async throws -> [Float] {
        if let position = queryCache.firstIndex(where: { $0.text == query }) {
            let cached = queryCache.remove(at: position)
            queryCache.append(cached)
            return cached.vector
        }
        let vectors = try await embedder.embed([query])
        try validate(vectors, textCount: 1, model: model)
        try checkGeneration(generation)
        let vector = vectors[0]
        queryCache.removeAll { $0.text == query }
        queryCache.append(CachedQuery(text: query, vector: vector))
        if queryCache.count > 10 { queryCache.removeFirst(queryCache.count - 10) }
        return vector
    }

    private func validate(_ vectors: [[Float]], textCount: Int, model: EmbeddingModelInfo) throws {
        guard vectors.count == textCount,
              vectors.allSatisfy({ $0.count == model.dimension && $0.allSatisfy(\.isFinite) && $0.contains(where: { $0 != 0 }) }) else {
            throw Failure(message: "The model returned incomplete or invalid embeddings.")
        }
    }

    private func checkRequest(_ request: UUID, threadID: String, generation: UUID) throws {
        try checkGeneration(generation)
        guard indexingRequests[threadID] == request else { throw CancellationError() }
    }

    private func checkGeneration(_ generation: UUID) throws {
        try Task.checkCancellation()
        guard self.generation == generation else { throw CancellationError() }
    }

    private func enqueueMutation(_ operation: @escaping @Sendable () async throws -> Void) -> Task<Void, Error> {
        let previous = lastMutation
        // Cross-actor calls are not FIFO; chaining commits ensures a reset follows every older write.
        let mutation = Task {
            _ = try? await previous?.value
            try await operation()
        }
        lastMutation = mutation
        return mutation
    }
}
