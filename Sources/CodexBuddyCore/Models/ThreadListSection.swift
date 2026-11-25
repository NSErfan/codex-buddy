public struct ThreadListSection: Identifiable, Sendable {
    public let id: String
    public let title: String?
    public let subtitle: String?
    public let isPinned: Bool
    public let results: [ThreadSearchResult]

    public init(id: String, title: String?, subtitle: String? = nil, isPinned: Bool = false, results: [ThreadSearchResult]) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.isPinned = isPinned
        self.results = results
    }
}
