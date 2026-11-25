import Foundation

public struct ChatThread: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public var title: String
    public var preview: String
    public var workingDirectory: String
    public var createdAt: Date
    public var updatedAt: Date
    public var isArchived: Bool
    public var projectID: String?
    public var isProjectAssignmentKnown: Bool
    public var model: String?
    public var reasoningEffort: String?

    public init(id: String, title: String, preview: String, workingDirectory: String, createdAt: Date, updatedAt: Date, isArchived: Bool, projectID: String? = nil, isProjectAssignmentKnown: Bool = false, model: String? = nil, reasoningEffort: String? = nil) {
        self.id = id
        self.title = title
        self.preview = preview
        self.workingDirectory = workingDirectory
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.isArchived = isArchived
        self.projectID = projectID
        self.isProjectAssignmentKnown = isProjectAssignmentKnown
        self.model = model
        self.reasoningEffort = reasoningEffort
    }

    public var projectName: String {
        workingDirectory.isEmpty ? "No project" : URL(fileURLWithPath: workingDirectory).lastPathComponent
    }

    public var reasoningEffortDisplayName: String? {
        guard let reasoningEffort, !reasoningEffort.isEmpty else { return nil }
        return reasoningEffort.lowercased() == "xhigh" ? "Extra High" : reasoningEffort.capitalized
    }

    public var modelConfiguration: String? {
        let components = [model, reasoningEffortDisplayName].compactMap { $0 }.filter { !$0.isEmpty }
        return components.isEmpty ? nil : components.joined(separator: " · ")
    }

    public var codexURL: URL? {
        guard UUID(uuidString: id) != nil else { return nil }
        return URL(string: "codex://threads/\(id)")
    }
}
