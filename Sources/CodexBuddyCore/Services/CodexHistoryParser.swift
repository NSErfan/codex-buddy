import Foundation

enum CodexHistoryParser {
    static func threads(from result: [String: Any], archived: Bool) throws -> [ChatThread] {
        guard let records = result["data"] as? [[String: Any]] else {
            throw ParseError.invalidThreadList
        }
        return records.compactMap { thread(from: $0, archived: archived) }
    }

    static func messages(from items: [[String: Any]]) -> [ChatMessage] {
        items.compactMap(message)
    }

    private static func thread(from record: [String: Any], archived: Bool) -> ChatThread? {
        guard let id = record["id"] as? String, UUID(uuidString: id) != nil else { return nil }
        let preview = record["preview"] as? String ?? ""
        let createdAt = timestamp(record["createdAt"]) ?? timestamp(record["updatedAt"]) ?? .distantPast
        return ChatThread(
            id: id,
            title: title(from: record, preview: preview),
            preview: preview,
            workingDirectory: record["cwd"] as? String ?? "",
            createdAt: createdAt,
            updatedAt: timestamp(record["updatedAt"]) ?? createdAt,
            isArchived: archived,
            projectID: (record["projectId"] as? String).flatMap(nonempty),
            isProjectAssignmentKnown: record.keys.contains("projectId"),
            model: (record["model"] as? String).flatMap(nonempty),
            reasoningEffort: (record["reasoningEffort"] as? String).flatMap(nonempty)
        )
    }

    private static func title(from record: [String: Any], preview: String) -> String {
        for key in ["name", "title"] {
            if let name = record[key] as? String, let title = nonempty(name) {
                return title
            }
        }
        let firstLine = preview.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        return nonempty(firstLine).map { String($0.prefix(120)) } ?? "Untitled chat"
    }

    private static func timestamp(_ value: Any?) -> Date? {
        guard let number = value as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID(),
              number.doubleValue.isFinite else { return nil }
        return Date(timeIntervalSince1970: number.doubleValue)
    }

    private static func message(from item: [String: Any]) -> ChatMessage? {
        guard let id = item["id"] as? String, nonempty(id) != nil else { return nil }
        let role: ChatMessage.Role
        let text: String
        switch item["type"] as? String {
        case "userMessage":
            role = .user
            text = userText(from: item)
        case "agentMessage":
            role = .assistant
            text = item["text"] as? String ?? ""
        default:
            return nil
        }
        guard nonempty(text) != nil else { return nil }
        return ChatMessage(id: id, role: role, text: text)
    }

    private static func userText(from item: [String: Any]) -> String {
        let content = item["content"] as? [[String: Any]] ?? []
        return content.compactMap { part -> String? in
            guard part["type"] as? String == "text" else { return nil }
            return part["text"] as? String
        }.joined(separator: "\n")
    }

    private static func nonempty(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private enum ParseError: LocalizedError {
        case invalidThreadList

        var errorDescription: String? {
            "Codex returned an unrecognized chat list. Update Codex and try refreshing again."
        }
    }
}
