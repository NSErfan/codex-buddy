import Foundation

public actor LibraryDatabase {
    private struct ValidationError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    private let connection: SQLiteConnection

    public init(url: URL) throws {
        let connection = try SQLiteConnection(url: url)
        try Self.prepareSchema(connection)
        self.connection = connection
    }

    /// Supply a complete source listing. Missing chats are hidden without removing their organization.
    public func synchronize(threads: [ChatThread]) throws -> [ChatThread] {
        try connection.transaction {
            try connection.execute("UPDATE threads SET available = 0")
            var pending: [ChatThread] = []
            for thread in threads {
                try upsertMetadata(thread)
                if try needsIndex(thread) { pending.append(thread) }
            }
            return pending
        }
    }

    public func index(messages: [ChatMessage], for thread: ChatThread) throws {
        let json = String(decoding: try JSONEncoder().encode(messages), as: UTF8.self)
        let body = messages.map(\.text).joined(separator: "\n\n")
        try connection.transaction {
            try connection.execute(
                "UPDATE threads SET messages_json = ?, body = ?, indexed_at = ? WHERE id = ? AND available = 1",
                [.text(json), .text(body), .real(thread.updatedAt.timeIntervalSince1970), .text(thread.id)]
            )
        }
    }

    public func search(_ query: String, filter: LibraryFilter = .all) throws -> [ThreadSearchResult] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let expression = SearchExpression.make(from: trimmed)
        if !trimmed.isEmpty && expression == nil { return [] }
        let (condition, bindings) = condition(for: filter)
        let rows: [[String: SQLiteConnection.Value]]
        if let expression {
            rows = try connection.rows(
                """
                SELECT \(Self.metadataColumns), snippet(thread_search, -1, '', '', ' … ', 32) AS excerpt
                FROM thread_search JOIN threads t ON t.rowid = thread_search.rowid
                WHERE thread_search MATCH ? AND t.available = 1 AND \(condition)
                ORDER BY bm25(thread_search, 9.0, 2.0, 1.0, 5.0), t.updated_at DESC, t.id
                """,
                [.text(expression)] + bindings
            )
        } else {
            rows = try connection.rows(
                "SELECT \(Self.metadataColumns), substr(t.preview, 1, 240) AS excerpt FROM threads t WHERE t.available = 1 AND \(condition) ORDER BY t.updated_at DESC, t.id",
                bindings
            )
        }
        return rows.map { row in
            ThreadSearchResult(thread: Self.thread(from: row), excerpt: row["excerpt"]?.string ?? "")
        }
    }

    public func messages(for threadID: String) throws -> [ChatMessage] {
        guard let row = try connection.rows("SELECT messages_json FROM threads WHERE id = ? AND available = 1", [.text(threadID)]).first,
              let data = row["messages_json"]?.string.data(using: .utf8) else { return [] }
        return try JSONDecoder().decode([ChatMessage].self, from: data)
    }

    public func thread(for threadID: String) throws -> ChatThread? {
        try connection.rows("SELECT \(Self.metadataColumns) FROM threads t WHERE t.id = ? AND t.available = 1", [.text(threadID)])
            .first.map(Self.thread)
    }

    public func setArchived(_ archived: Bool, threadID: String) throws {
        try connection.execute("UPDATE threads SET archived = ? WHERE id = ?", [.integer(archived ? 1 : 0), .text(threadID)])
    }

    public func remove(threadID: String) throws {
        try connection.execute("DELETE FROM threads WHERE id = ?", [.text(threadID)])
    }

    public func labels(kind: OrganizerLabel.Kind) throws -> [OrganizerLabel] {
        try connection.rows("SELECT * FROM labels WHERE kind = ? ORDER BY normalized_name", [.text(kind.rawValue)])
            .compactMap(Self.label)
    }

    public func labels(for threadID: String, kind: OrganizerLabel.Kind) throws -> [OrganizerLabel] {
        try connection.rows(
            "SELECT l.* FROM labels l JOIN memberships m ON m.label_id = l.id WHERE m.thread_id = ? AND l.kind = ? ORDER BY l.normalized_name",
            [.text(threadID), .text(kind.rawValue)]
        ).compactMap(Self.label)
    }

    public func createLabel(name: String, kind: OrganizerLabel.Kind) throws -> OrganizerLabel {
        let name = try validatedName(name)
        let normalized = normalizedName(name)
        if let existing = try connection.rows("SELECT * FROM labels WHERE kind = ? AND normalized_name = ?", [.text(kind.rawValue), .text(normalized)]).first.flatMap(Self.label) {
            return existing
        }
        let label = OrganizerLabel(id: UUID().uuidString, name: name, kind: kind)
        try connection.execute("INSERT INTO labels (id, name, normalized_name, kind) VALUES (?, ?, ?, ?)", [.text(label.id), .text(name), .text(normalized), .text(kind.rawValue)])
        return label
    }

    public func renameLabel(id: String, name: String) throws {
        let name = try validatedName(name)
        let normalized = normalizedName(name)
        guard let row = try connection.rows("SELECT kind FROM labels WHERE id = ?", [.text(id)]).first else { return }
        let duplicate = try connection.rows("SELECT id FROM labels WHERE kind = ? AND normalized_name = ? AND id != ?", [row["kind"] ?? .null, .text(normalized), .text(id)])
        guard duplicate.isEmpty else { throw ValidationError(message: "That name is already in use.") }
        try connection.transaction {
            let affected = try memberIDs(of: id)
            try connection.execute("UPDATE labels SET name = ?, normalized_name = ? WHERE id = ?", [.text(name), .text(normalized), .text(id)])
            for threadID in affected { try updateLabelNames(for: threadID) }
        }
    }

    public func deleteLabel(id: String) throws {
        try connection.transaction {
            let affected = try memberIDs(of: id)
            try connection.execute("DELETE FROM labels WHERE id = ?", [.text(id)])
            for threadID in affected { try updateLabelNames(for: threadID) }
        }
    }

    public func setLabel(_ labelID: String, on threadID: String, included: Bool) throws {
        try connection.transaction {
            if included {
                try connection.execute("INSERT OR IGNORE INTO memberships (thread_id, label_id) VALUES (?, ?)", [.text(threadID), .text(labelID)])
            } else {
                try connection.execute("DELETE FROM memberships WHERE thread_id = ? AND label_id = ?", [.text(threadID), .text(labelID)])
            }
            try updateLabelNames(for: threadID)
        }
    }

    public func summary() throws -> LibrarySummary {
        let row = try connection.rows("SELECT count(*) AS total, sum(CASE WHEN indexed_at = updated_at THEN 1 ELSE 0 END) AS indexed FROM threads WHERE available = 1").first
        return LibrarySummary(threadCount: Int(row?["total"]?.number ?? 0), indexedCount: Int(row?["indexed"]?.number ?? 0))
    }

    /// Retains cached text while scheduling every discovered chat for a fresh history read.
    public func invalidateIndex() throws {
        try connection.execute("UPDATE threads SET indexed_at = NULL")
    }

    private func upsertMetadata(_ thread: ChatThread) throws {
        try connection.execute(
            """
            INSERT INTO threads (id, title, preview, cwd, created_at, updated_at, archived, project_id, project_assignment_known, model, reasoning_effort, available)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 1)
            ON CONFLICT(id) DO UPDATE SET title = excluded.title, preview = excluded.preview,
            cwd = excluded.cwd, created_at = excluded.created_at, updated_at = excluded.updated_at,
            archived = excluded.archived, project_id = excluded.project_id,
            project_assignment_known = excluded.project_assignment_known, model = excluded.model,
            reasoning_effort = excluded.reasoning_effort, available = 1
            """,
            [.text(thread.id), .text(thread.title), .text(thread.preview), .text(thread.workingDirectory),
             .real(thread.createdAt.timeIntervalSince1970), .real(thread.updatedAt.timeIntervalSince1970), .integer(thread.isArchived ? 1 : 0),
             thread.projectID.map(SQLiteConnection.Value.text) ?? .null, .integer(thread.isProjectAssignmentKnown ? 1 : 0),
             thread.model.map(SQLiteConnection.Value.text) ?? .null, thread.reasoningEffort.map(SQLiteConnection.Value.text) ?? .null]
        )
    }

    private func needsIndex(_ thread: ChatThread) throws -> Bool {
        let rows = try connection.rows("SELECT id FROM threads WHERE id = ? AND (indexed_at IS NULL OR indexed_at != updated_at)", [.text(thread.id)])
        return !rows.isEmpty
    }

    private func condition(for filter: LibraryFilter) -> (String, [SQLiteConnection.Value]) {
        switch filter {
        case .all:
            return ("t.archived = 0", [])
        case .recent:
            return ("t.archived = 0 AND t.updated_at >= ?", [.real(Date().addingTimeInterval(-7 * 24 * 60 * 60).timeIntervalSince1970)])
        case .archived:
            return ("t.archived = 1", [])
        case .tag(let id), .collection(let id):
            return ("EXISTS (SELECT 1 FROM memberships m WHERE m.thread_id = t.id AND m.label_id = ?)", [.text(id)])
        }
    }

    private func memberIDs(of labelID: String) throws -> [String] {
        try connection.rows("SELECT thread_id FROM memberships WHERE label_id = ?", [.text(labelID)]).map { $0["thread_id"]?.string ?? "" }
    }

    private func updateLabelNames(for threadID: String) throws {
        let names = try connection.rows("SELECT l.name FROM labels l JOIN memberships m ON m.label_id = l.id WHERE m.thread_id = ? ORDER BY l.normalized_name", [.text(threadID)])
            .map { $0["name"]?.string ?? "" }.joined(separator: "\n")
        try connection.execute("UPDATE threads SET label_names = ? WHERE id = ?", [.text(names), .text(threadID)])
    }

    private func validatedName(_ name: String) throws -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ValidationError(message: "Enter a name first.") }
        return trimmed
    }

    private func normalizedName(_ name: String) -> String {
        name.precomposedStringWithCanonicalMapping.folding(options: .caseInsensitive, locale: Locale(identifier: "en_US_POSIX"))
    }

    private static func thread(from row: [String: SQLiteConnection.Value]) -> ChatThread {
        ChatThread(
            id: row["id"]?.string ?? "",
            title: row["title"]?.string ?? "",
            preview: row["preview"]?.string ?? "",
            workingDirectory: row["cwd"]?.string ?? "",
            createdAt: Date(timeIntervalSince1970: row["created_at"]?.number ?? 0),
            updatedAt: Date(timeIntervalSince1970: row["updated_at"]?.number ?? 0),
            isArchived: row["archived"]?.number == 1,
            projectID: row["project_id"].flatMap { if case .text(let value) = $0 { return value }; return nil },
            isProjectAssignmentKnown: row["project_assignment_known"]?.number == 1,
            model: row["model"].flatMap { if case .text(let value) = $0 { return value }; return nil },
            reasoningEffort: row["reasoning_effort"].flatMap { if case .text(let value) = $0 { return value }; return nil }
        )
    }

    private static func label(from row: [String: SQLiteConnection.Value]) -> OrganizerLabel? {
        guard let kind = OrganizerLabel.Kind(rawValue: row["kind"]?.string ?? "") else { return nil }
        return OrganizerLabel(id: row["id"]?.string ?? "", name: row["name"]?.string ?? "", kind: kind)
    }

    private static func prepareSchema(_ connection: SQLiteConnection) throws {
        let version = try connection.rows("PRAGMA user_version").first?["user_version"]?.number ?? 0
        guard version <= 4 else { throw ValidationError(message: "This library was created by a newer version of Codex Buddy.") }
        // Opening the shared cache must not wait for an indexer unless a migration is needed.
        guard version < 4 else { return }
        try connection.transaction {
            for statement in schema { try connection.execute(statement) }
            if version == 1 { try connection.execute("ALTER TABLE threads ADD COLUMN project_id TEXT") }
            if version == 1 || version == 2 {
                try connection.execute("ALTER TABLE threads ADD COLUMN project_assignment_known INTEGER NOT NULL DEFAULT 0")
            }
            if (1...3).contains(version) {
                try connection.execute("ALTER TABLE threads ADD COLUMN model TEXT")
                try connection.execute("ALTER TABLE threads ADD COLUMN reasoning_effort TEXT")
            }
            try connection.execute("PRAGMA user_version = 4")
        }
    }

    private static let metadataColumns = "t.id, t.title, t.preview, t.cwd, t.created_at, t.updated_at, t.archived, t.project_id, t.project_assignment_known, t.model, t.reasoning_effort"

    private static let schema = [
        """
        CREATE TABLE IF NOT EXISTS threads (
            id TEXT PRIMARY KEY, title TEXT NOT NULL, preview TEXT NOT NULL, cwd TEXT NOT NULL,
            created_at REAL NOT NULL, updated_at REAL NOT NULL, archived INTEGER NOT NULL DEFAULT 0,
            available INTEGER NOT NULL DEFAULT 1, indexed_at REAL, project_id TEXT,
            project_assignment_known INTEGER NOT NULL DEFAULT 0, model TEXT, reasoning_effort TEXT,
            body TEXT NOT NULL DEFAULT '', label_names TEXT NOT NULL DEFAULT '', messages_json TEXT NOT NULL DEFAULT '[]'
        )
        """,
        "CREATE INDEX IF NOT EXISTS threads_recency ON threads (available, archived, updated_at DESC)",
        """
        CREATE TABLE IF NOT EXISTS labels (
            id TEXT PRIMARY KEY, name TEXT NOT NULL, normalized_name TEXT NOT NULL,
            kind TEXT NOT NULL CHECK (kind IN ('tag', 'collection')), UNIQUE (kind, normalized_name)
        )
        """,
        """
        CREATE TABLE IF NOT EXISTS memberships (
            thread_id TEXT NOT NULL REFERENCES threads(id) ON DELETE CASCADE,
            label_id TEXT NOT NULL REFERENCES labels(id) ON DELETE CASCADE,
            PRIMARY KEY (thread_id, label_id)
        )
        """,
        "CREATE INDEX IF NOT EXISTS memberships_label ON memberships (label_id, thread_id)",
        """
        CREATE VIRTUAL TABLE IF NOT EXISTS thread_search USING fts5 (
            title, preview, body, label_names, content = 'threads', content_rowid = 'rowid',
            tokenize = 'unicode61 remove_diacritics 2', prefix = '2 3 4'
        )
        """,
        """
        CREATE TRIGGER IF NOT EXISTS threads_insert AFTER INSERT ON threads BEGIN
            INSERT INTO thread_search (rowid, title, preview, body, label_names)
            VALUES (new.rowid, new.title, new.preview, new.body, new.label_names);
        END
        """,
        """
        CREATE TRIGGER IF NOT EXISTS threads_delete AFTER DELETE ON threads BEGIN
            INSERT INTO thread_search (thread_search, rowid, title, preview, body, label_names)
            VALUES ('delete', old.rowid, old.title, old.preview, old.body, old.label_names);
        END
        """,
        """
        CREATE TRIGGER IF NOT EXISTS threads_update AFTER UPDATE OF title, preview, body, label_names ON threads
        WHEN old.title != new.title OR old.preview != new.preview OR old.body != new.body OR old.label_names != new.label_names BEGIN
            INSERT INTO thread_search (thread_search, rowid, title, preview, body, label_names)
            VALUES ('delete', old.rowid, old.title, old.preview, old.body, old.label_names);
            INSERT INTO thread_search (rowid, title, preview, body, label_names)
            VALUES (new.rowid, new.title, new.preview, new.body, new.label_names);
        END
        """
    ]
}
