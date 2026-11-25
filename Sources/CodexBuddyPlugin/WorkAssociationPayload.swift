import CodexBuddyCore
import Foundation

enum WorkAssociationPayload {
    static func make(_ association: WorkAssociation) -> [String: Any] {
        var result: [String: Any] = [
            "jira": association.jira.map(item),
            "pullRequests": association.pullRequests.map(item),
            "suggestions": association.suggestions.map { ["kind": $0.reference.kind.rawValue, "url": $0.reference.url, "key": $0.reference.key, "source": $0.source.rawValue] },
            "jiraMode": association.overrides.jira.mode.rawValue,
            "pullRequestMode": association.overrides.pullRequest.mode.rawValue,
            "loading": association.loading
        ]
        result["jiraValue"] = association.overrides.jira.reference?.url
        result["pullRequestValue"] = association.overrides.pullRequest.reference?.url
        result["error"] = association.error
        result["updatedAt"] = association.checkedAt?.timeIntervalSince1970
        return result
    }

    private static func item(_ item: WorkAssociation.Item) -> [String: Any] {
        var result: [String: Any] = ["url": item.reference.url, "key": item.reference.key, "source": item.source]
        if let metadata = item.metadata {
            result["title"] = metadata.title
            result["status"] = metadata.status
            result["statusCategory"] = metadata.statusCategory
            result["updatedAt"] = metadata.fetchedAt.timeIntervalSince1970
            if item.reference.kind == .jira { result["assignee"] = metadata.assignee ?? "Unassigned" }
        }
        result["error"] = item.error
        return result
    }
}
