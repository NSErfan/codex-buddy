public struct SearchPassage: Identifiable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case title, message
    }

    public let id: String
    public let text: String
    public let kind: Kind

    public init(id: String, text: String, kind: Kind) {
        self.id = id
        self.text = text
        self.kind = kind
    }
}
