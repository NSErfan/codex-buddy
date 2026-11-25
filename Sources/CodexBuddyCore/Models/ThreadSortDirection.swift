public enum ThreadSortDirection: String, CaseIterable, Identifiable, Sendable {
    case ascending
    case descending

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .ascending: return "Ascending"
        case .descending: return "Descending"
        }
    }
}
