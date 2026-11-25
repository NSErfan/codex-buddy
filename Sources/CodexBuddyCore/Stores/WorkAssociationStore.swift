import Foundation

final class WorkAssociationStore {
    private let connection: SQLiteConnection
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    init(url: URL) throws {
        connection = try SQLiteConnection(url: url)
        try connection.execute("CREATE TABLE IF NOT EXISTS associations (thread_id TEXT PRIMARY KEY, overrides TEXT, snapshot TEXT)")
        try connection.execute("CREATE TABLE IF NOT EXISTS metadata (url TEXT PRIMARY KEY, value TEXT NOT NULL)")
        try connection.execute("CREATE TABLE IF NOT EXISTS attachments (thread_id TEXT PRIMARY KEY, value TEXT NOT NULL)")
    }

    func overrides(for threadID: String) throws -> WorkAssociation.Overrides {
        guard let json = try connection.rows("SELECT overrides FROM associations WHERE thread_id = ?", [.text(threadID)]).first?["overrides"]?.string,
              !json.isEmpty else { return WorkAssociation.Overrides() }
        return try decoder.decode(WorkAssociation.Overrides.self, from: Data(json.utf8))
    }

    func setOverrides(_ overrides: WorkAssociation.Overrides, for threadID: String) throws {
        try connection.execute(
            "INSERT INTO associations (thread_id, overrides) VALUES (?, ?) ON CONFLICT(thread_id) DO UPDATE SET overrides = excluded.overrides, snapshot = NULL",
            [.text(threadID), .text(try json(overrides))]
        )
    }

    func snapshot(for threadID: String) throws -> WorkAssociation? {
        guard let value = try connection.rows("SELECT snapshot FROM associations WHERE thread_id = ?", [.text(threadID)]).first?["snapshot"]?.string,
              !value.isEmpty else { return nil }
        return try decoder.decode(WorkAssociation.self, from: Data(value.utf8))
    }

    func save(_ snapshot: WorkAssociation, for threadID: String) throws {
        try connection.execute(
            "INSERT INTO associations (thread_id, snapshot) VALUES (?, ?) ON CONFLICT(thread_id) DO UPDATE SET snapshot = excluded.snapshot",
            [.text(threadID), .text(try json(snapshot))]
        )
    }

    func metadata(for reference: WorkReference) throws -> WorkMetadata? {
        guard let value = try connection.rows("SELECT value FROM metadata WHERE url = ?", [.text(reference.url)]).first?["value"]?.string else { return nil }
        return try decoder.decode(WorkMetadata.self, from: Data(value.utf8))
    }

    func save(_ metadata: WorkMetadata) throws {
        try connection.execute(
            "INSERT INTO metadata (url, value) VALUES (?, ?) ON CONFLICT(url) DO UPDATE SET value = excluded.value",
            [.text(metadata.reference.url), .text(try json(metadata))]
        )
    }

    func attachments(for threadID: String) throws -> [WorkReference] {
        guard let value = try connection.rows("SELECT value FROM attachments WHERE thread_id = ?", [.text(threadID)]).first?["value"]?.string else { return [] }
        return try decoder.decode([WorkReference].self, from: Data(value.utf8))
    }

    func saveAttachments(_ references: [WorkReference], for threadID: String) throws {
        try connection.execute(
            "INSERT INTO attachments (thread_id, value) VALUES (?, ?) ON CONFLICT(thread_id) DO UPDATE SET value = excluded.value",
            [.text(threadID), .text(try json(references))]
        )
    }

    func remove(threadID: String) throws {
        try connection.transaction {
            try connection.execute("DELETE FROM associations WHERE thread_id = ?", [.text(threadID)])
            try connection.execute("DELETE FROM attachments WHERE thread_id = ?", [.text(threadID)])
        }
    }

    private func json<T: Encodable>(_ value: T) throws -> String {
        String(decoding: try encoder.encode(value), as: UTF8.self)
    }
}
