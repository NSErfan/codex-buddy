import Foundation

public struct WorkMetadata: Codable, Equatable, Sendable {
    public let reference: WorkReference
    public var title: String
    public var status: String
    public var statusCategory: String
    public var assignee: String?
    public var jiraCandidates: [WorkLinkCandidate]
    public var fetchedAt: Date

    public var jiraReferences: [WorkReference] { jiraCandidates.map(\.reference) }

    public init(reference: WorkReference, title: String, status: String, statusCategory: String, assignee: String? = nil, jiraCandidates: [WorkLinkCandidate] = [], fetchedAt: Date = Date()) {
        self.reference = reference
        self.title = title
        self.status = status
        self.statusCategory = statusCategory
        self.assignee = assignee
        self.jiraCandidates = jiraCandidates
        self.fetchedAt = fetchedAt
    }
}
