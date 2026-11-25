import Foundation

public struct OrganizerLabel: Identifiable, Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case tag, collection
    }

    public let id: String
    public var name: String
    public let kind: Kind

    public init(id: String, name: String, kind: Kind) {
        self.id = id
        self.name = name
        self.kind = kind
    }
}
