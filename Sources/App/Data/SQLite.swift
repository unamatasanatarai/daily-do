import Foundation
import SQLite3

/// The one error type of the data and agent layers; its description is shown to the user or the AI as is.
struct AppError: Error, CustomStringConvertible, Equatable {
    let description: String

    init(_ description: String) {
        self.description = description
    }
}

/// A value that can be bound to a `?` placeholder of a SQLite statement.
protocol SQLBindable {
    func bind(to statement: OpaquePointer, at index: Int32) -> Int32
}

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

extension Int: SQLBindable {
    func bind(to statement: OpaquePointer, at index: Int32) -> Int32 {
        sqlite3_bind_int64(statement, index, Int64(self))
    }
}

extension Int64: SQLBindable {
    func bind(to statement: OpaquePointer, at index: Int32) -> Int32 {
        sqlite3_bind_int64(statement, index, self)
    }
}

extension Double: SQLBindable {
    func bind(to statement: OpaquePointer, at index: Int32) -> Int32 {
        sqlite3_bind_double(statement, index, self)
    }
}

extension Bool: SQLBindable {
    func bind(to statement: OpaquePointer, at index: Int32) -> Int32 {
        sqlite3_bind_int64(statement, index, self ? 1 : 0)
    }
}

extension String: SQLBindable {
    func bind(to statement: OpaquePointer, at index: Int32) -> Int32 {
        sqlite3_bind_text(statement, index, self, -1, sqliteTransient)
    }
}

/// One result row, keyed by column name. SQL NULL columns are absent.
typealias Row = [String: Any]

extension Dictionary where Key == String, Value == Any {
    func int(_ key: String) -> Int64 {
        self[key] as? Int64 ?? 0
    }

    func double(_ key: String) -> Double? {
        self[key] as? Double
    }

    func text(_ key: String) -> String? {
        self[key] as? String
    }

    func string(_ key: String) -> String {
        text(key) ?? ""
    }

    func number(_ key: String) -> Double {
        double(key) ?? 0
    }
}

/// A thin wrapper over the system SQLite library: statements, parameters, rows and transactions.
final class SQLiteDatabase {
    private let handle: OpaquePointer

    init(path: String) throws {
        var db: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        let code = sqlite3_open_v2(path, &db, flags, nil)
        guard code == SQLITE_OK, let opened = db else {
            sqlite3_close_v2(db)
            throw AppError("Cannot open database at \(path) (SQLite code \(code))")
        }
        handle = opened
        sqlite3_busy_timeout(opened, 5000)
    }

    deinit {
        sqlite3_close_v2(handle)
    }

    var lastInsertID: Int64 {
        sqlite3_last_insert_rowid(handle)
    }

    /// Changes whenever another connection (the app, the CLI or the MCP server) commits to the file.
    func dataVersion() throws -> Int64 {
        try query("PRAGMA data_version").first?.int("data_version") ?? 0
    }

    func execute(_ sql: String) throws {
        try check(sqlite3_exec(handle, sql, nil, nil, nil))
    }

    @discardableResult
    func run(_ sql: String, _ params: [SQLBindable?] = []) throws -> Int {
        try withStatement(sql, params) { statement in
            try check(sqlite3_step(statement))
        }
        return Int(sqlite3_changes(handle))
    }

    func query(_ sql: String, _ params: [SQLBindable?] = []) throws -> [Row] {
        try withStatement(sql, params) { statement in
            var rows: [Row] = []
            while try step(statement) {
                rows.append(readRow(statement))
            }
            return rows
        }
    }

    /// Runs `body` in one write transaction; nested calls join the outer transaction.
    func transaction<T>(_ body: () throws -> T) throws -> T {
        if sqlite3_get_autocommit(handle) == 0 {
            return try body()
        }
        try execute("BEGIN IMMEDIATE")
        do {
            let result = try body()
            try execute("COMMIT")
            return result
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    private func check(_ code: Int32) throws {
        guard code == SQLITE_OK || code == SQLITE_DONE || code == SQLITE_ROW else {
            throw AppError(String(cString: sqlite3_errmsg(handle)))
        }
    }

    private func step(_ statement: OpaquePointer) throws -> Bool {
        let code = sqlite3_step(statement)
        try check(code)
        return code == SQLITE_ROW
    }

    private func withStatement<T>(_ sql: String, _ params: [SQLBindable?], _ body: (OpaquePointer) throws -> T) throws -> T {
        var prepared: OpaquePointer?
        try check(sqlite3_prepare_v2(handle, sql, -1, &prepared, nil))
        guard let statement = prepared else { throw AppError("Empty SQL statement") }
        defer { sqlite3_finalize(statement) }
        for (offset, value) in params.enumerated() {
            let index = Int32(offset + 1)
            try check(value?.bind(to: statement, at: index) ?? sqlite3_bind_null(statement, index))
        }
        return try body(statement)
    }

    private func readRow(_ statement: OpaquePointer) -> Row {
        var row: Row = [:]
        for column in 0..<sqlite3_column_count(statement) {
            row[String(cString: sqlite3_column_name(statement, column))] = readColumn(statement, column)
        }
        return row
    }

    private func readColumn(_ statement: OpaquePointer, _ column: Int32) -> Any? {
        switch sqlite3_column_type(statement, column) {
        case SQLITE_INTEGER: return sqlite3_column_int64(statement, column)
        case SQLITE_FLOAT: return sqlite3_column_double(statement, column)
        case SQLITE_TEXT: return String(cString: sqlite3_column_text(statement, column))
        default: return nil
        }
    }
}
