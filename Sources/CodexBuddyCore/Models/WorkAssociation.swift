import Foundation

public struct WorkAssociation: Codable, Equatable, Sendable {
    public enum Mode: String, Codable, Sendable { case automatic, manual, none }

    public struct Selection: Codable, Equatable, Sendable {
        public var mode: Mode
        public var reference: WorkReference?

        public init(mode: Mode = .automatic, reference: WorkReference? = nil) {
            self.mode = mode
            self.reference = mode == .manual ? reference : nil
        }
    }

    public struct Overrides: Codable, Equatable, Sendable {
        public var jira: Selection
        public var pullRequest: Selection

        public init(jira: Selection = Selection(), pullRequest: Selection = Selection()) {
            self.jira = jira
            self.pullRequest = pullRequest
        }
    }

    public struct Item: Codable, Equatable, Sendable {
        public let reference: WorkReference
        public let source: String
        public var metadata: WorkMetadata?
        public var error: String?

        public init(reference: WorkReference, source: String, metadata: WorkMetadata? = nil, error: String? = nil) {
            self.reference = reference
            self.source = source
            self.metadata = metadata
            self.error = error
        }
    }

    public var jira: [Item] = []
    public var pullRequests: [Item] = []
    public var suggestions: [WorkLinkCandidate] = []
    public var overrides = Overrides()
    public var loading = false
    public var error: String?
    public var checkedAt: Date?
    public var contextVersion: String?

    public init() { }
}
