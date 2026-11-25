public struct HybridSearchRanker: Sendable {
    private let minimumSimilarity: Double

    public init(minimumSimilarity: Double = 0.40) {
        self.minimumSimilarity = minimumSimilarity
    }

    public func rank(keywordResults: [ThreadSearchResult], semanticMatches: [SemanticMatch], threads: [ChatThread]) -> [ThreadSearchResult] {
        let allowedThreads = Dictionary(threads.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var included = Set<String>()
        var results = keywordResults.filter { allowedThreads[$0.id] != nil && included.insert($0.id).inserted }
        let candidates = semanticMatches.filter(isRelevant)
        for match in candidates.sorted(by: Self.precedes) {
            guard let thread = allowedThreads[match.threadID], included.insert(thread.id).inserted else { continue }
            results.append(ThreadSearchResult(
                thread: thread,
                excerpt: match.passage.text,
                matchKind: match.passage.kind == .title ? .topic : .content
            ))
        }
        return results
    }

    public func passages(from matches: [SemanticMatch]) -> [SearchPassage] {
        matches.filter(isRelevant).sorted(by: Self.precedes).map(\.passage)
    }

    private func isRelevant(_ match: SemanticMatch) -> Bool {
        match.score.isFinite && match.score >= minimumSimilarity
    }

    private static func precedes(_ lhs: SemanticMatch, _ rhs: SemanticMatch) -> Bool {
        if lhs.score != rhs.score { return lhs.score > rhs.score }
        if lhs.threadID != rhs.threadID { return lhs.threadID < rhs.threadID }
        if lhs.passage.kind != rhs.passage.kind { return lhs.passage.kind == .title }
        return lhs.passage.id < rhs.passage.id
    }
}
