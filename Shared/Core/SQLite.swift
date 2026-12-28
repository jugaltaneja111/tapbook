import Foundation
import SQLite3

enum SQLiteError: Error, Equatable, LocalizedError {
    case message(String)

    var errorDescription: String? {
        switch self {
        case let .message(text):
            return text
        }
    }
}

/// A small wrapper around `libsqlite3`. Each connection is serialized with `SQLITE_OPEN_FULLMUTEX`.
final class SQLiteConnection {
    private var handle: OpaquePointer?

    init(path: String, standalone: Bool = false) throws {
        var db: OpaquePointer?
        let flags = (standalone ? SQLITE_OPEN_READONLY : (SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE)) | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(path, &db, flags, nil) == SQLITE_OK else {
            let message = db.map { String(cString: sqlite3_errmsg($0)) } ?? "Unable to open the database"
            sqlite3_close(db)
            throw SQLiteError.message(message)
        }
        handle = db
        sqlite3_busy_timeout(db, 3_000)
        try execute("PRAGMA foreign_keys = ON")
        if !standalone { try execute("PRAGMA journal_mode = WAL") }
    }

    func close() {
        if handle != nil {
            sqlite3_close(handle)
            handle = nil
        }
    }

    deinit {
        close()
    }

    func execute(_ sql: String) throws {
        try run(sql, [])
    }

    func run(_ sql: String, _ bindings: [SQLiteValue]) throws {
        let statement = try prepare(sql, bindings)
        defer { sqlite3_finalize(statement) }
        let result = sqlite3_step(statement)
        guard result == SQLITE_DONE || result == SQLITE_ROW else {
            throw SQLiteError.message(errorMessage)
        }
    }

    func query(_ sql: String, _ bindings: [SQLiteValue] = []) throws -> [SQLiteRow] {
        let statement = try prepare(sql, bindings)
        defer { sqlite3_finalize(statement) }
        var rows: [SQLiteRow] = []
        while true {
            let result = sqlite3_step(statement)
            if result == SQLITE_ROW {
                rows.append(SQLiteRow(statement: statement))
                continue
            }
            if result == SQLITE_DONE {
                return rows
            }
            throw SQLiteError.message(errorMessage)
        }
    }

    private func prepare(_ sql: String, _ bindings: [SQLiteValue]) throws -> OpaquePointer? {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK else {
            throw SQLiteError.message(errorMessage)
        }
        for (offset, value) in bindings.enumerated() {
            try value.bind(statement, index: Int32(offset + 1))
        }
        return statement
    }

    private var errorMessage: String {
        guard let handle else { return "Unknown database error" }
        return String(cString: sqlite3_errmsg(handle))
    }
}

enum SQLiteValue {
    case text(String)
    case int(Int64)
    case double(Double)
    case null

    func bind(_ statement: OpaquePointer?, index: Int32) throws {
        let result: Int32
        switch self {
        case let .text(text):
            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            result = text.withCString { sqlite3_bind_text(statement, index, $0, -1, transient) }
        case let .int(value):
            result = sqlite3_bind_int64(statement, index, value)
        case let .double(value):
            result = sqlite3_bind_double(statement, index, value)
        case .null:
            result = sqlite3_bind_null(statement, index)
        }
        guard result == SQLITE_OK else {
            throw SQLiteError.message("Couldn't bind a database value")
        }
    }
}

struct SQLiteRow {
    private let values: [String: SQLiteValue]

    init(statement: OpaquePointer?) {
        var values: [String: SQLiteValue] = [:]
        let count = sqlite3_column_count(statement)
        for column in 0..<count {
            let rawName = sqlite3_column_name(statement, column)
            let name = rawName.map { String(cString: $0) } ?? ""
            switch sqlite3_column_type(statement, column) {
            case SQLITE_NULL:
                values[name] = .null
            case SQLITE_INTEGER:
                values[name] = .int(sqlite3_column_int64(statement, column))
            case SQLITE_FLOAT:
                values[name] = .double(sqlite3_column_double(statement, column))
            default:
                let bytes = Int(sqlite3_column_bytes(statement, column))
                if bytes > 0, let raw = sqlite3_column_text(statement, column) {
                    let data = Data(bytes: raw, count: bytes)
                    values[name] = .text(String(data: data, encoding: .utf8) ?? "")
                } else {
                    values[name] = .text("")
                }
            }
        }
        self.values = values
    }

    func text(_ name: String) -> String {
        switch values[name] {
        case let .text(value):
            return value
        case let .int(value):
            return String(value)
        case let .double(value):
            return String(value)
        case .null, .none:
            return ""
        }
    }

    func int(_ name: String) -> Int64 {
        switch values[name] {
        case let .int(value):
            return value
        case let .double(value):
            return Int64(value)
        case let .text(value):
            return Int64(value) ?? 0
        case .null, .none:
            return 0
        }
    }

    func double(_ name: String) -> Double {
        switch values[name] {
        case let .double(value):
            return value
        case let .int(value):
            return Double(value)
        case let .text(value):
            return Double(value) ?? 0
        case .null, .none:
            return 0
        }
    }

    func optionalDouble(_ name: String) -> Double? {
        switch values[name] {
        case .null, .none:
            return nil
        default:
            return double(name)
        }
    }

    func optionalText(_ name: String) -> String? {
        switch values[name] {
        case .null, .none:
            return nil
        default:
            return text(name)
        }
    }
}
