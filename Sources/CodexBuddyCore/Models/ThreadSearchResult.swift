public struct ThreadSearchResult: Identifiable, Hashable, Sendable {
    public enum MatchKind: Hashable, Sendable {
        case keyword, topic, content
    }

    public let thread: ChatThread
    public let excerpt: String
    public let matchKind: MatchKind

    public var id: String { thread.id }

    public init(thread: ChatThread, excerpt: String, matchKind: MatchKind = .keyword) {
        self.thread = thread
        self.excerpt = excerpt
        self.matchKind = matchKind
    }
}
