import Accelerate
import Foundation

public actor SemanticIndex {
    public struct Record: Sendable {
        public let fingerprint: String
        public let passages: [EmbeddedPassage]
    }

    private struct StoredRecord {
        let dimension: Int
        let record: Record
    }

    private struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { "Couldn’t use the meaning search index: \(message)" }
    }

    private let connection: SQLiteConnection
    private var cache: [String: [String: StoredRecord]] = [:]
    private var dataVersion: Double?

    public init(url: URL) throws {
        let connection = try SQLiteConnection(url: url)
        try Self.prepareSchema(connection)
        self.connection = connection
    }

    public func record(for threadID: String, modelID: String) throws -> Record? {
        try refreshCacheIfNeeded()
        if let cached = cache[modelID] { return cached[threadID]?.record }
        return try loadRecords(modelID: modelID, threadID: threadID)[threadID]?.record
    }

    public func replace(threadID: String, fingerprint: String, model: EmbeddingModelInfo, passages: [EmbeddedPassage]) throws {
        try Self.validateIdentity(threadID: threadID, model: model)
        let normalized = try Self.normalize(passages, dimension: model.dimension)
        try connection.transaction {
            try connection.execute("DELETE FROM semantic_records WHERE thread_id = ?", [.text(threadID)])
            try insertRecord(threadID: threadID, fingerprint: fingerprint, model: model, passages: normalized)
        }
        cache.removeAll(keepingCapacity: true)
    }

    public func matches(vector: [Float], model: EmbeddingModelInfo, allowedThreadIDs: Set<String>, limit: Int = 30) throws -> [SemanticMatch] {
        guard limit > 0, !allowedThreadIDs.isEmpty else { return [] }
        try refreshCacheIfNeeded()
        let query = try Self.normalize(vector, dimension: model.dimension)
        let stored = try records(modelID: model.id)
        var matches: [SemanticMatch] = []
        for threadID in allowedThreadIDs.sorted() {
            try Task.checkCancellation()
            guard let record = stored[threadID], record.dimension == model.dimension else { continue }
            if let match = Self.bestMatch(query: query, threadID: threadID, passages: record.record.passages) {
                matches.append(match)
            }
        }
        return Array(matches.sorted(by: Self.precedes).prefix(limit))
    }

    public func indexedCount(modelID: String, allowedThreadIDs: Set<String>) throws -> Int {
        try refreshCacheIfNeeded()
        let stored = try records(modelID: modelID)
        return allowedThreadIDs.reduce(0) { $0 + (stored[$1] == nil ? 0 : 1) }
    }

    public func passageMatches(vector: [Float], model: EmbeddingModelInfo, threadID: String) throws -> [SemanticMatch] {
        let query = try Self.normalize(vector, dimension: model.dimension)
        guard let record = try record(for: threadID, modelID: model.id),
              record.passages.allSatisfy({ $0.vector.count == query.count }) else { return [] }
        return try record.passages.map { embedded in
            try Task.checkCancellation()
            return Self.match(query: query, threadID: threadID, embedded: embedded)
        }.sorted(by: Self.precedes)
    }

    public func invalidate() throws {
        try connection.execute("DELETE FROM semantic_records")
        cache.removeAll(keepingCapacity: true)
    }

    public func remove(threadID: String) throws {
        try connection.execute("DELETE FROM semantic_records WHERE thread_id = ?", [.text(threadID)])
        cache.removeAll(keepingCapacity: true)
    }

    private func refreshCacheIfNeeded() throws {
        guard let currentVersion = try connection.rows("PRAGMA data_version").first?["data_version"]?.number else { return }
        if let dataVersion, dataVersion != currentVersion { cache.removeAll(keepingCapacity: true) }
        dataVersion = currentVersion
    }

    private func insertRecord(threadID: String, fingerprint: String, model: EmbeddingModelInfo, passages: [EmbeddedPassage]) throws {
        try connection.execute(
            "INSERT INTO semantic_records (thread_id, model_id, dimension, fingerprint, passage_count) VALUES (?, ?, ?, ?, ?)",
            [.text(threadID), .text(model.id), .integer(Int64(model.dimension)), .text(fingerprint), .integer(Int64(passages.count))]
        )
        for (position, embedded) in passages.enumerated() {
            let passage = embedded.passage
            try connection.execute(
                "INSERT INTO semantic_passages (thread_id, passage_id, position, kind, text, vector) VALUES (?, ?, ?, ?, ?, ?)",
                [.text(threadID), .text(passage.id), .integer(Int64(position)), .text(passage.kind.rawValue), .text(passage.text), .blob(Self.encode(embedded.vector))]
            )
        }
    }

    private func records(modelID: String) throws -> [String: StoredRecord] {
        if let cached = cache[modelID] { return cached }
        let loaded = try loadRecords(modelID: modelID)
        cache[modelID] = loaded
        return loaded
    }

    private func loadRecords(modelID: String, threadID: String? = nil) throws -> [String: StoredRecord] {
        let threadClause = threadID == nil ? "" : " AND r.thread_id = ?"
        let parameters: [SQLiteConnection.Value] = [.text(modelID)] + (threadID.map { [.text($0)] } ?? [])
        let metadata = try connection.rows("SELECT r.* FROM semantic_records r WHERE r.model_id = ?\(threadClause)", parameters)
        let rows = try connection.rows(
            """
            SELECT p.* FROM semantic_passages p JOIN semantic_records r ON r.thread_id = p.thread_id
            WHERE r.model_id = ?\(threadClause) ORDER BY p.thread_id, p.position
            """, parameters
        )
        let grouped = Dictionary(grouping: rows) { $0["thread_id"]?.string ?? "" }
        var loaded: [String: StoredRecord] = [:]
        for row in metadata {
            guard let threadID = row["thread_id"]?.string,
                  let dimension = Int(exactly: row["dimension"]?.number ?? 0), dimension > 0,
                  let count = Int(exactly: row["passage_count"]?.number ?? -1), count >= 0 else { continue }
            let passageRows = grouped[threadID] ?? []
            guard passageRows.count == count else { continue }
            let passages = passageRows.compactMap { Self.passage(from: $0, dimension: dimension) }
            // An incomplete record is rebuilt by the caller instead of silently omitting part of a chat.
            guard passages.count == count else { continue }
            loaded[threadID] = StoredRecord(
                dimension: dimension,
                record: Record(fingerprint: row["fingerprint"]?.string ?? "", passages: passages)
            )
        }
        return loaded
    }

    private static func passage(from row: [String: SQLiteConnection.Value], dimension: Int) -> EmbeddedPassage? {
        guard let id = row["passage_id"]?.string, !id.isEmpty,
              let kind = SearchPassage.Kind(rawValue: row["kind"]?.string ?? ""),
              let data = row["vector"]?.data,
              let vector = decode(data, dimension: dimension),
              let normalized = try? normalize(vector, dimension: dimension) else { return nil }
        return EmbeddedPassage(passage: SearchPassage(id: id, text: row["text"]?.string ?? "", kind: kind), vector: normalized)
    }

    private static func normalize(_ passages: [EmbeddedPassage], dimension: Int) throws -> [EmbeddedPassage] {
        var identifiers = Set<String>()
        return try passages.map { embedded in
            guard !embedded.passage.id.isEmpty, identifiers.insert(embedded.passage.id).inserted else {
                throw Failure(message: "Passage identifiers must be nonempty and unique within a chat.")
            }
            return EmbeddedPassage(passage: embedded.passage, vector: try normalize(embedded.vector, dimension: dimension))
        }
    }

    private static func normalize(_ vector: [Float], dimension: Int) throws -> [Float] {
        guard dimension > 0, vector.count == dimension, vector.allSatisfy(\.isFinite) else {
            throw Failure(message: "The embedding does not match its model’s dimensions or contains invalid values.")
        }
        let magnitude = sqrt(vector.reduce(0.0) { $0 + Double($1) * Double($1) })
        guard magnitude.isFinite, magnitude > 0 else { throw Failure(message: "An embedding has no usable direction.") }
        return vector.map { Float(Double($0) / magnitude) }
    }

    private static func validateIdentity(threadID: String, model: EmbeddingModelInfo) throws {
        guard !threadID.isEmpty, !model.id.isEmpty, model.dimension > 0 else {
            throw Failure(message: "A chat and a valid embedding model are required.")
        }
    }

    private static func bestMatch(query: [Float], threadID: String, passages: [EmbeddedPassage]) -> SemanticMatch? {
        var best: SemanticMatch?
        for embedded in passages {
            let match = match(query: query, threadID: threadID, embedded: embedded)
            if best.map({ precedes(match, $0) }) ?? true { best = match }
        }
        return best
    }

    private static func match(query: [Float], threadID: String, embedded: EmbeddedPassage) -> SemanticMatch {
        var dot: Float = 0
        vDSP_dotpr(query, 1, embedded.vector, 1, &dot, vDSP_Length(query.count))
        return SemanticMatch(threadID: threadID, passage: embedded.passage, score: max(-1, min(1, Double(dot))))
    }

    private static func precedes(_ lhs: SemanticMatch, _ rhs: SemanticMatch) -> Bool {
        if lhs.score != rhs.score { return lhs.score > rhs.score }
        if lhs.threadID != rhs.threadID { return lhs.threadID < rhs.threadID }
        if lhs.passage.kind != rhs.passage.kind { return lhs.passage.kind == .title }
        return lhs.passage.id < rhs.passage.id
    }

    private static func encode(_ vector: [Float]) -> Data {
        // Fixed little-endian IEEE 754 values keep persisted vectors independent of host byte order.
        var words = vector.map { $0.bitPattern.littleEndian }
        return words.withUnsafeMutableBytes { Data($0) }
    }

    private static func decode(_ data: Data, dimension: Int) -> [Float]? {
        guard dimension > 0, dimension <= Int.max / 4, data.count == dimension * 4 else { return nil }
        return data.withUnsafeBytes { bytes in
            (0..<dimension).map { index in
                let bits = bytes.loadUnaligned(fromByteOffset: index * 4, as: UInt32.self)
                return Float(bitPattern: UInt32(littleEndian: bits))
            }
        }
    }

    private static func prepareSchema(_ connection: SQLiteConnection) throws {
        let version = try connection.rows("PRAGMA user_version").first?["user_version"]?.number ?? 0
        guard version <= 1 else { throw Failure(message: "This index was created by a newer version of Codex Buddy.") }
        guard version < 1 else { return }
        try connection.transaction {
            try connection.execute("""
                CREATE TABLE IF NOT EXISTS semantic_records (
                    thread_id TEXT PRIMARY KEY, model_id TEXT NOT NULL, dimension INTEGER NOT NULL,
                    fingerprint TEXT NOT NULL, passage_count INTEGER NOT NULL
                )
                """)
            try connection.execute("CREATE INDEX IF NOT EXISTS semantic_records_model ON semantic_records (model_id)")
            try connection.execute("""
                CREATE TABLE IF NOT EXISTS semantic_passages (
                    thread_id TEXT NOT NULL REFERENCES semantic_records(thread_id) ON DELETE CASCADE,
                    passage_id TEXT NOT NULL, position INTEGER NOT NULL, kind TEXT NOT NULL,
                    text TEXT NOT NULL, vector BLOB NOT NULL, PRIMARY KEY (thread_id, passage_id)
                )
                """)
            try connection.execute("PRAGMA user_version = 1")
        }
    }
}
