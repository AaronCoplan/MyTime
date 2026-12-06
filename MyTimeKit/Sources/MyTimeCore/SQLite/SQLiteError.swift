import Foundation
import SQLite3

/// A failure reported by SQLite, with enough detail to tell which statement failed and why.
public struct SQLiteError: Error, Sendable, Hashable, CustomStringConvertible {
    /// Primary result code, such as `SQLITE_CONSTRAINT` (19).
    public var code: Int32
    /// Extended result code, such as `SQLITE_CONSTRAINT_CHECK` (275).
    public var extendedCode: Int32
    public var message: String
    /// The statement that failed, when there was one.
    public var sql: String?

    public init(code: Int32, extendedCode: Int32, message: String, sql: String?) {
        self.code = code
        self.extendedCode = extendedCode
        self.message = message
        self.sql = sql
    }

    public var isConstraintViolation: Bool { code == SQLITE_CONSTRAINT }

    public var description: String {
        var text = "SQLite error \(code) (extended \(extendedCode)): \(message)"
        if let sql { text += " [\(sql)]" }
        return text
    }
}

extension SQLiteError {
    /// Reads the connection's current error state. Call immediately after the failing call.
    init(handle: OpaquePointer?, code: Int32, sql: String?) {
        let extended = handle.map { sqlite3_extended_errcode($0) } ?? code
        // The handle's message can belong to an earlier call when `code` came from elsewhere
        // (for example sqlite3_backup_step), so fall back to the generic text for the code.
        let message: String
        if let handle, extended & 0xFF == code & 0xFF, let text = sqlite3_errmsg(handle) {
            message = String(cString: text)
        } else {
            message = String(cString: sqlite3_errstr(code))
        }
        self.init(code: code & 0xFF, extendedCode: extended, message: message, sql: sql)
    }
}
