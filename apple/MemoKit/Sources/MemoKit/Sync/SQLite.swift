import Foundation
import SQLite3

public struct SQLiteError: Error, Sendable {
    public var code: Int32
    public var message: String
}

/// What a row or a condition has in one place.
enum SQLiteValue {
    case null
    case integer(Int)
    case text(String)
    case blob(Data)

    static func optional(_ text: String?) -> SQLiteValue { text.map(SQLiteValue.text) ?? .null }
}

/// One connection to a file. Whoever has it uses it from one place at a time.
final class SQLite {
    private var handle: OpaquePointer?
    private var statements: [String: OpaquePointer] = [:]
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    private static let waitMilliseconds: Int32 = 5000

    init(path: String) throws {
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX
        guard sqlite3_open_v2(path, &handle, flags, nil) == SQLITE_OK else {
            let error = failure
            sqlite3_close_v2(handle)
            handle = nil
            throw error
        }
        sqlite3_busy_timeout(handle, Self.waitMilliseconds)
        try run("PRAGMA journal_mode = WAL")
        try run("PRAGMA synchronous = NORMAL")
    }

    deinit { close() }

    func close() {
        for statement in statements.values { sqlite3_finalize(statement) }
        statements = [:]
        sqlite3_close_v2(handle)
        handle = nil
    }

    private var failure: SQLiteError {
        SQLiteError(code: sqlite3_errcode(handle), message: sqlite3_errmsg(handle).map { String(cString: $0) } ?? "")
    }

    var lastRowId: Int { Int(sqlite3_last_insert_rowid(handle)) }

    /// Runs several commands without values.
    func execute(_ commands: String) throws {
        guard sqlite3_exec(handle, commands, nil, nil, nil) == SQLITE_OK else { throw failure }
    }

    func run(_ command: String, _ values: [SQLiteValue] = []) throws {
        _ = try read(command, values) { _ in }
    }

    /// Reads all rows. A command is prepared once and kept.
    func read<Item>(_ command: String, _ values: [SQLiteValue] = [], _ make: (SQLiteRow) throws -> Item) throws -> [Item] {
        let statement = try prepare(command)
        defer {
            sqlite3_reset(statement)
            sqlite3_clear_bindings(statement)
        }
        for (index, value) in values.enumerated() { bind(value, to: statement, at: Int32(index + 1)) }
        var items: [Item] = []
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: items.append(try make(SQLiteRow(statement: statement)))
            case SQLITE_DONE: return items
            default: throw failure
            }
        }
    }

    /// Everything in `work` happens, or nothing of it.
    func transaction<Result>(_ work: () throws -> Result) throws -> Result {
        try execute("BEGIN IMMEDIATE")
        do {
            let result = try work()
            try execute("COMMIT")
            return result
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    private func prepare(_ command: String) throws -> OpaquePointer {
        if let known = statements[command] { return known }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, command, -1, &statement, nil) == SQLITE_OK, let statement else { throw failure }
        statements[command] = statement
        return statement
    }

    private func bind(_ value: SQLiteValue, to statement: OpaquePointer, at index: Int32) {
        switch value {
        case .null: sqlite3_bind_null(statement, index)
        case .integer(let number): sqlite3_bind_int64(statement, index, Int64(number))
        case .text(let text): sqlite3_bind_text(statement, index, text, -1, Self.transient)
        case .blob(let data):
            _ = data.withUnsafeBytes { bytes in
                bytes.isEmpty
                    ? sqlite3_bind_zeroblob(statement, index, 0)
                    : sqlite3_bind_blob(statement, index, bytes.baseAddress, Int32(bytes.count), Self.transient)
            }
        }
    }
}

struct SQLiteRow {
    fileprivate let statement: OpaquePointer

    func int(_ column: Int32) -> Int { Int(sqlite3_column_int64(statement, column)) }
    func numberIfAny(_ column: Int32) -> Double? { sqlite3_column_type(statement, column) == SQLITE_NULL ? nil : sqlite3_column_double(statement, column) }
    func text(_ column: Int32) -> String { sqlite3_column_text(statement, column).map { String(cString: $0) } ?? "" }
    func textIfAny(_ column: Int32) -> String? { sqlite3_column_type(statement, column) == SQLITE_NULL ? nil : text(column) }

    func data(_ column: Int32) -> Data {
        guard let bytes = sqlite3_column_blob(statement, column) else { return Data() }
        return Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, column)))
    }
}
