import Foundation
import SQLite3

/// A value to bind to a statement parameter.
enum SQLiteValue: Hashable, Sendable {
    case null
    case integer(Int64)
    case real(Double)
    case text(String)
    case blob(Data)
}

extension SQLiteValue: ExpressibleByNilLiteral, ExpressibleByIntegerLiteral, ExpressibleByStringLiteral,
    ExpressibleByFloatLiteral {
    init(nilLiteral: ()) { self = .null }
    init(integerLiteral value: Int64) { self = .integer(value) }
    init(stringLiteral value: String) { self = .text(value) }
    init(floatLiteral value: Double) { self = .real(value) }

    static func int(_ value: Int) -> SQLiteValue { .integer(Int64(value)) }
    static func bool(_ value: Bool) -> SQLiteValue { .integer(value ? 1 : 0) }
    static func optionalText(_ value: String?) -> SQLiteValue { value.map(SQLiteValue.text) ?? .null }
}

/// The destructor sentinel that makes SQLite copy bound text and blobs before the call returns.
private var transientDestructor: sqlite3_destructor_type {
    unsafeBitCast(OpaquePointer(bitPattern: -1), to: sqlite3_destructor_type.self)
}

/// One prepared statement. Finalized by `finalize()`, by `SQLiteConnection.withStatement`, or at
/// the latest when the last reference goes away; ARC makes all three deterministic.
final class SQLiteStatement {
    let sql: String
    private var handle: OpaquePointer?
    private let connection: OpaquePointer

    init(connection: OpaquePointer, sql: String) throws {
        self.connection = connection
        self.sql = sql
        var statement: OpaquePointer?
        // The tail points into the C string, so read it before that buffer goes away.
        let (rc, remainder) = sql.withCString { cString -> (Int32, String) in
            var tail: UnsafePointer<CChar>?
            let rc = sqlite3_prepare_v2(connection, cString, -1, &statement, &tail)
            return (rc, tail.map { String(cString: $0) } ?? "")
        }
        guard rc == SQLITE_OK, let statement else {
            sqlite3_finalize(statement)
            throw SQLiteError(handle: connection, code: rc, sql: sql)
        }
        // A second statement in the string would be silently ignored, which hides bugs.
        if !remainder.allSatisfy({ $0.isWhitespace || $0 == ";" }) {
            sqlite3_finalize(statement)
            throw SQLiteError(code: SQLITE_MISUSE, extendedCode: SQLITE_MISUSE,
                              message: "more than one statement passed to prepare", sql: sql)
        }
        handle = statement
    }

    deinit { finalize() }

    func finalize() {
        if let handle { sqlite3_finalize(handle) }
        handle = nil
    }

    private var statement: OpaquePointer {
        guard let handle else { preconditionFailure("statement used after finalize: \(sql)") }
        return handle
    }

    private func check(_ rc: Int32) throws {
        if rc != SQLITE_OK { throw SQLiteError(handle: connection, code: rc, sql: sql) }
    }

    /// Resets the statement and binds `values` to parameters 1...n.
    func bind(_ values: [SQLiteValue]) throws {
        sqlite3_reset(statement)
        sqlite3_clear_bindings(statement)
        let expected = Int(sqlite3_bind_parameter_count(statement))
        guard values.count == expected else {
            throw SQLiteError(code: SQLITE_RANGE, extendedCode: SQLITE_RANGE,
                              message: "expected \(expected) parameters, got \(values.count)", sql: sql)
        }
        for (offset, value) in values.enumerated() {
            try bind(value, at: Int32(offset + 1))
        }
    }

    private func bind(_ value: SQLiteValue, at index: Int32) throws {
        switch value {
        case .null:
            try check(sqlite3_bind_null(statement, index))
        case .integer(let int):
            try check(sqlite3_bind_int64(statement, index, int))
        case .real(let double):
            try check(sqlite3_bind_double(statement, index, double))
        case .text(var string):
            // Explicit length keeps embedded NULs; an empty buffer may have no base address, and
            // binding a nil pointer would store NULL rather than ''.
            let rc = string.withUTF8 { buffer -> Int32 in
                guard let base = buffer.baseAddress, buffer.count > 0 else {
                    return sqlite3_bind_text(statement, index, "", 0, transientDestructor)
                }
                return base.withMemoryRebound(to: CChar.self, capacity: buffer.count) {
                    sqlite3_bind_text(statement, index, $0, Int32(buffer.count), transientDestructor)
                }
            }
            try check(rc)
        case .blob(let data):
            let rc = data.withUnsafeBytes { buffer -> Int32 in
                guard let base = buffer.baseAddress, buffer.count > 0 else {
                    return sqlite3_bind_zeroblob(statement, index, 0)
                }
                return sqlite3_bind_blob(statement, index, base, Int32(buffer.count), transientDestructor)
            }
            try check(rc)
        }
    }

    /// Advances one row. Returns true when a row is available, false when the statement is done.
    @discardableResult
    func step() throws -> Bool {
        let rc = sqlite3_step(statement)
        switch rc {
        case SQLITE_ROW: return true
        case SQLITE_DONE: return false
        default:
            // Reset so the statement no longer holds locks and can be reused.
            sqlite3_reset(statement)
            throw SQLiteError(handle: connection, code: rc, sql: sql)
        }
    }

    /// Binds, steps to completion and resets. For statements that return no rows.
    func run(_ values: [SQLiteValue] = []) throws {
        try bind(values)
        while try step() {}
        sqlite3_reset(statement)
    }

    /// Binds and collects every row.
    func query<T>(_ values: [SQLiteValue] = [], _ row: (SQLiteStatement) throws -> T) throws -> [T] {
        try bind(values)
        defer { sqlite3_reset(statement) }
        var rows: [T] = []
        while try step() { rows.append(try row(self)) }
        return rows
    }

    func reset() { sqlite3_reset(statement) }

    // MARK: Columns (0-based)

    var columnCount: Int { Int(sqlite3_column_count(statement)) }

    func isNull(_ column: Int) -> Bool { sqlite3_column_type(statement, Int32(column)) == SQLITE_NULL }

    func int64(_ column: Int) -> Int64 { sqlite3_column_int64(statement, Int32(column)) }

    func int(_ column: Int) -> Int { Int(int64(column)) }

    func double(_ column: Int) -> Double { sqlite3_column_double(statement, Int32(column)) }

    func bool(_ column: Int) -> Bool { int64(column) != 0 }

    func text(_ column: Int) -> String {
        let index = Int32(column)
        guard let pointer = sqlite3_column_text(statement, index) else { return "" }
        let count = Int(sqlite3_column_bytes(statement, index))
        return String(decoding: UnsafeBufferPointer(start: pointer, count: count), as: UTF8.self)
    }

    func optionalText(_ column: Int) -> String? { isNull(column) ? nil : text(column) }

    func optionalInt64(_ column: Int) -> Int64? { isNull(column) ? nil : int64(column) }

    func blob(_ column: Int) -> Data {
        let index = Int32(column)
        guard let pointer = sqlite3_column_blob(statement, index) else { return Data() }
        return Data(bytes: pointer, count: Int(sqlite3_column_bytes(statement, index)))
    }
}
