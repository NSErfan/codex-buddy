import CSQLite
import Foundation

final class SQLiteConnection {
    enum Value {
        case text(String)
        case integer(Int64)
        case real(Double)
        case blob(Data)
        case null

        var string: String {
            if case .text(let value) = self { return value }
            return ""
        }

        var number: Double {
            switch self {
            case .real(let value): return value
            case .integer(let value): return Double(value)
            default: return 0
            }
        }

        var data: Data? {
            if case .blob(let data) = self { return data }
            return nil
        }
    }

    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { "Couldn’t update the local library: \(message)" }
    }

    private var handle: OpaquePointer?
    private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    init(url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let status = sqlite3_open_v2(url.path, &handle, SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX, nil)
        guard status == SQLITE_OK else {
            let failure = error()
            if let handle { sqlite3_close(handle) }
            handle = nil
            throw failure
        }
        sqlite3_busy_timeout(handle, 5_000)
        try execute("PRAGMA foreign_keys = ON")
        try execute("PRAGMA journal_mode = WAL")
    }

    deinit {
        if let handle { sqlite3_close(handle) }
    }

    func execute(_ sql: String, _ values: [Value] = []) throws {
        let statement = try prepare(sql, values)
        defer { sqlite3_finalize(statement) }
        var status = sqlite3_step(statement)
        while status == SQLITE_ROW { status = sqlite3_step(statement) }
        guard status == SQLITE_DONE else { throw error() }
    }

    func rows(_ sql: String, _ values: [Value] = []) throws -> [[String: Value]] {
        let statement = try prepare(sql, values)
        defer { sqlite3_finalize(statement) }
        var result: [[String: Value]] = []
        var status = sqlite3_step(statement)
        while status == SQLITE_ROW {
            var row: [String: Value] = [:]
            for column in 0..<sqlite3_column_count(statement) {
                let name = String(cString: sqlite3_column_name(statement, column))
                row[name] = value(at: column, in: statement)
            }
            result.append(row)
            status = sqlite3_step(statement)
        }
        guard status == SQLITE_DONE else { throw error() }
        return result
    }

    func transaction<T>(_ operation: () throws -> T) throws -> T {
        try execute("BEGIN IMMEDIATE")
        do {
            let result = try operation()
            try execute("COMMIT")
            return result
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    private func prepare(_ sql: String, _ values: [Value]) throws -> OpaquePointer {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw error()
        }
        do {
            for (index, value) in values.enumerated() {
                try bind(value, at: Int32(index + 1), to: statement)
            }
            return statement
        } catch {
            sqlite3_finalize(statement)
            throw error
        }
    }

    private func bind(_ value: Value, at index: Int32, to statement: OpaquePointer) throws {
        let status: Int32
        switch value {
        case .text(let text): status = sqlite3_bind_text(statement, index, text, Int32(text.utf8.count), transient)
        case .integer(let number): status = sqlite3_bind_int64(statement, index, number)
        case .real(let number): status = sqlite3_bind_double(statement, index, number)
        case .blob(let data):
            status = data.withUnsafeBytes { bytes in
                sqlite3_bind_blob(statement, index, bytes.baseAddress, Int32(bytes.count), transient)
            }
        case .null: status = sqlite3_bind_null(statement, index)
        }
        guard status == SQLITE_OK else { throw error() }
    }

    private func value(at column: Int32, in statement: OpaquePointer) -> Value {
        switch sqlite3_column_type(statement, column) {
        case SQLITE_INTEGER: return .integer(sqlite3_column_int64(statement, column))
        case SQLITE_FLOAT: return .real(sqlite3_column_double(statement, column))
        case SQLITE_TEXT:
            guard let text = sqlite3_column_text(statement, column) else { return .text("") }
            let bytes = UnsafeBufferPointer(start: text, count: Int(sqlite3_column_bytes(statement, column)))
            return .text(String(decoding: bytes, as: UTF8.self))
        case SQLITE_BLOB:
            let count = Int(sqlite3_column_bytes(statement, column))
            guard let bytes = sqlite3_column_blob(statement, column) else { return .blob(Data()) }
            return .blob(Data(bytes: bytes, count: count))
        default: return .null
        }
    }

    private func error() -> Failure {
        Failure(message: handle.map { String(cString: sqlite3_errmsg($0)) } ?? "The database could not be opened.")
    }
}
