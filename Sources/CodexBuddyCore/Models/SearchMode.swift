public enum SearchMode: String, CaseIterable, Identifiable, Sendable {
    case smart, keyword

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .smart: "Smart"
        case .keyword: "Keyword"
        }
    }
}
