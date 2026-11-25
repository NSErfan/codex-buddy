public enum ThreadSort: String, CaseIterable, Identifiable, Sendable {
    case automatic
    case createdAt
    case updatedAt

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .automatic: return "Recommended"
        case .createdAt: return "Date created"
        case .updatedAt: return "Last updated"
        }
    }
}
