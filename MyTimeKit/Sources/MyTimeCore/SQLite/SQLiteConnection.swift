import Foundation
import SQLite3

/// Collects the tables written by the current transaction and hands them over only once SQLite
/// has committed. The update hook also fires for statements that are later rejected or rolled
/// back, so `pending` alone is not evidence of a change.
final class SQLiteChangeTracker {
    fileprivate(set) var pending: Set<String> = []
    fileprivate(set) var committed: Set<String> = []

    fileprivate func clearPending() { pending.removeAll(keepingCapacity: true) }

    /// Committed tables since the last call.
    func takeCommitted() -> Set<String> {
        defer { committed.removeAll() }
        return committed
    }

    func discardAll() {
        pending.removeAll()
        committed.removeAll()
    }
}

/// One SQLite connection. Not thread safe and not Sendable: exactly one owner (the `Store`
/// actor) uses it. The handle is closed in `deinit`.
final class SQLiteConnection {
    enum Location {
        case file(URL)
        case inMemory
    }

    private let handle: OpaquePointer
    /// Lives as long as the connection because the C hooks hold an unretained pointer to it.
    let changeTracker = SQLiteChangeTracker()

    init(location: Location, readOnly: Bool = false) throws {
        let path: String
        switch location {
        case .file(let url): path = url.path(percentEncoded: false)
        case .inMemory: path = ":memory:"
        }
        // NOMUTEX: the owner serialises access, so SQLite's own locking is redundant.
        var flags = SQLITE_OPEN_NOMUTEX | SQLITE_OPEN_EXRESCODE
        flags |= readOnly ? SQLITE_OPEN_READONLY : (SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE)
        var db: OpaquePointer?
        let rc = sqlite3_open_v2(path, &db, flags, nil)
        guard rc == SQLITE_OK, let db else {
            let error = SQLiteError(handle: db, code: rc, sql: nil)
            sqlite3_close_v2(db)
            throw error
        }
        handle = db
        installHooks()
    }

    deinit {
        sqlite3_update_hook(handle, nil, nil)
        sqlite3_commit_hook(handle, nil, nil)
        sqlite3_rollback_hook(handle, nil, nil)
        // close_v2 defers the close until any statement still alive is finalized.
        sqlite3_close_v2(handle)
    }

    private func installHooks() {
        let context = Unmanaged.passUnretained(changeTracker).toOpaque()
        sqlite3_update_hook(handle, { context, _, _, table, _ in
            guard let context, let table else { return }
            Unmanaged<SQLiteChangeTracker>.fromOpaque(context).takeUnretainedValue()
                .pending.insert(String(cString: table))
        }, context)
        sqlite3_commit_hook(handle, { context in
            guard let context else { return 0 }
            let tracker = Unmanaged<SQLiteChangeTracker>.fromOpaque(context).takeUnretainedValue()
            tracker.committed.formUnion(tracker.pending)
            tracker.clearPending()
            return 0 // let the commit proceed
        }, context)
        sqlite3_rollback_hook(handle, { context in
            guard let context else { return }
            Unmanaged<SQLiteChangeTracker>.fromOpaque(context).takeUnretainedValue().clearPending()
        }, context)
    }

    // MARK: Statements

    func prepare(_ sql: String) throws -> SQLiteStatement {
        try SQLiteStatement(connection: handle, sql: sql)
    }

    /// Prepares `sql`, runs `body`, and finalizes the statement before returning.
    func withStatement<T>(_ sql: String, _ body: (SQLiteStatement) throws -> T) throws -> T {
        let statement = try prepare(sql)
        defer { statement.finalize() }
        return try body(statement)
    }

    /// Runs one or more statements that take no parameters. Result rows are discarded.
    func execute(_ sql: String) throws {
        var message: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(handle, sql, nil, nil, &message)
        defer { sqlite3_free(message) }
        guard rc == SQLITE_OK else {
            var error = SQLiteError(handle: handle, code: rc, sql: sql)
            if let message { error.message = String(cString: message) }
            throw error
        }
    }

    /// Runs one statement with parameters.
    func run(_ sql: String, _ values: [SQLiteValue] = []) throws {
        try withStatement(sql) { try $0.run(values) }
    }

    func query<T>(_ sql: String, _ values: [SQLiteValue] = [], _ row: (SQLiteStatement) throws -> T) throws -> [T] {
        try withStatement(sql) { try $0.query(values, row) }
    }

    /// The first column of the first row, or nil when there is no row or it is NULL.
    func scalarInt(_ sql: String, _ values: [SQLiteValue] = []) throws -> Int? {
        try query(sql, values) { $0.optionalInt64(0) }.first.flatMap { $0.map(Int.init) }
    }

    func scalarText(_ sql: String, _ values: [SQLiteValue] = []) throws -> String? {
        try query(sql, values) { $0.optionalText(0) }.first ?? nil
    }

    /// Rows changed by the most recent INSERT, UPDATE or DELETE.
    var changes: Int { Int(sqlite3_changes(handle)) }

    var isInTransaction: Bool { sqlite3_get_autocommit(handle) == 0 }

    // MARK: Transactions

    /// Runs `body` in a `BEGIN IMMEDIATE` transaction. Commits if it returns, rolls back if it
    /// throws. Returns the body's result and the tables committed by this transaction.
    func immediateTransaction<T>(_ body: () throws -> T) throws -> (value: T, tables: Set<String>) {
        try transaction(rollbackAlways: false, body)
    }

    /// Runs `body` in a `BEGIN IMMEDIATE` transaction and always rolls back, for dry runs.
    func dryRun<T>(_ body: () throws -> T) throws -> T {
        try transaction(rollbackAlways: true, body).value
    }

    /// True only while a transaction body runs, so a nested call (a programming error) can be told
    /// apart from a transaction SQLite still holds open after a failed ROLLBACK.
    private var inTransactionBody = false

    /// A ROLLBACK that failed leaves SQLite's transaction open, and nothing in it was ever
    /// committed. Rolls it back so that a read does not see its rows as if they were saved and a
    /// write or backup does not trip over its lock. Does nothing inside a transaction body, whose
    /// transaction is not stale. Run before every transaction, read and backup.
    func closeStaleTransaction() throws {
        guard isInTransaction, !inTransactionBody else { return }
        try? execute("ROLLBACK")
        if isInTransaction {
            throw SQLiteError(code: SQLITE_MISUSE, extendedCode: SQLITE_MISUSE,
                              message: "an earlier transaction could not be rolled back", sql: nil)
        }
    }

    private func transaction<T>(rollbackAlways: Bool, _ body: () throws -> T) throws -> (value: T, tables: Set<String>) {
        precondition(!inTransactionBody, "nested transaction")
        try closeStaleTransaction()
        changeTracker.discardAll()
        try execute("BEGIN IMMEDIATE")
        inTransactionBody = true
        defer { inTransactionBody = false }
        let value: T
        do {
            value = try body()
            if rollbackAlways {
                try execute("ROLLBACK")
            } else {
                try execute("COMMIT")
            }
        } catch {
            // COMMIT can fail and leave the transaction open; make sure nothing is left behind.
            // If the ROLLBACK fails too, the next transaction retries it (see above).
            if isInTransaction { try? execute("ROLLBACK") }
            changeTracker.discardAll()
            throw error
        }
        return (value, rollbackAlways ? [] : changeTracker.takeCommitted())
    }

    // MARK: Header values

    var userVersion: Int {
        get throws { try scalarInt("PRAGMA user_version") ?? 0 }
    }

    func setUserVersion(_ version: Int) throws {
        try execute("PRAGMA user_version = \(version)")
    }

    var applicationID: Int32 {
        get throws { Int32(truncatingIfNeeded: try scalarInt("PRAGMA application_id") ?? 0) }
    }

    func setApplicationID(_ id: Int32) throws {
        try execute("PRAGMA application_id = \(id)")
    }

    // MARK: Backup

    /// Copies the whole main database into `destination` with the online backup API.
    func backup(into destination: SQLiteConnection) throws {
        guard let backup = sqlite3_backup_init(destination.handle, "main", handle, "main") else {
            throw SQLiteError(handle: destination.handle, code: sqlite3_errcode(destination.handle), sql: nil)
        }
        let stepResult = sqlite3_backup_step(backup, -1)
        let finishResult = sqlite3_backup_finish(backup)
        guard stepResult == SQLITE_DONE else {
            throw SQLiteError(handle: destination.handle, code: stepResult, sql: nil)
        }
        guard finishResult == SQLITE_OK else {
            throw SQLiteError(handle: destination.handle, code: finishResult, sql: nil)
        }
    }
}
