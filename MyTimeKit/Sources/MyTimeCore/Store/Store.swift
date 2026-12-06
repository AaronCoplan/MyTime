import Foundation
import SQLite3

public enum StoreTable: Sendable, Hashable {
    case activityType, entry, importBatch

    init?(tableName: String) {
        switch tableName {
        case "activity_type": self = .activityType
        case "entry": self = .entry
        case "import_batch": self = .importBatch
        default: return nil
        }
    }
}

/// What one committed write touched.
public struct StoreChange: Sendable, Hashable {
    public var tables: Set<StoreTable>

    public init(tables: Set<StoreTable>) { self.tables = tables }
}

/// The app's single source of truth: one SQLite connection, used only from this actor.
///
/// Every public write is one `BEGIN IMMEDIATE` transaction that commits whole or not at all,
/// and subscribers hear about it only once the commit has succeeded.
public actor Store {
    public enum Location: Sendable {
        case file(URL)
        case inMemory
    }

    let db: SQLiteConnection
    private let broadcaster = ChangeBroadcaster()

    public init(location: Location) throws {
        let connectionLocation: SQLiteConnection.Location
        switch location {
        case .file(let url):
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            connectionLocation = .file(url)
        case .inMemory:
            connectionLocation = .inMemory
        }
        do {
            let connection = try SQLiteConnection(location: connectionLocation)
            try Schema.prepare(connection)
            try Self.repairTimerRules(connection)
            db = connection
        } catch {
            throw Self.storeError(error)
        }
    }

    /// A new stream per call; every subscriber receives every committed change. Unbounded buffering.
    /// The stream finishes when the store is released.
    public nonisolated func changes() -> AsyncStream<StoreChange> {
        broadcaster.subscribe()
    }

    // MARK: Transactions

    /// Runs `body` as one immediate transaction, then tells subscribers what it committed.
    func write<T>(_ body: () throws -> T) throws -> T {
        let result: (value: T, tables: Set<String>)
        do {
            result = try db.immediateTransaction(body)
        } catch {
            throw Self.storeError(error)
        }
        let tables = Set(result.tables.compactMap(StoreTable.init(tableName:)))
        if !tables.isEmpty { broadcaster.send(StoreChange(tables: tables)) }
        return result.value
    }

    /// Runs `body` in a transaction that is always rolled back.
    func dryRun<T>(_ body: () throws -> T) throws -> T {
        do {
            return try db.dryRun(body)
        } catch {
            throw Self.storeError(error)
        }
    }

    func read<T>(_ body: () throws -> T) throws -> T {
        do {
            try db.closeStaleTransaction()
            return try body()
        } catch {
            throw Self.storeError(error)
        }
    }

    /// Test and diagnostics access to the connection. Bypasses every store rule.
    func withConnection<T: Sendable>(_ body: @Sendable (SQLiteConnection) throws -> T) throws -> T {
        try body(db)
    }

    static func storeError(_ error: any Error) -> any Error {
        if let error = error as? SQLiteError { return StoreError.database(error) }
        return error
    }

    // MARK: Row mapping

    static let typeColumns = "id, name, parent_id, color, sort_order, archived_at"
    static let entryColumns = "id, type_id, start_at, end_at, comment, approximate, import_batch_id"
    static let batchColumns = "id, source, file_name, file_sha256, imported_at, entry_count"

    static func activityType(_ row: SQLiteStatement) throws -> ActivityType {
        ActivityType(id: try uuid(row, 0), name: row.text(1), parentID: try optionalUUID(row, 2),
                     colorHex: row.text(3), sortOrder: row.int(4), archivedAt: optionalDate(row, 5))
    }

    static func entry(_ row: SQLiteStatement) throws -> Entry {
        Entry(id: try uuid(row, 0), typeID: try uuid(row, 1), start: date(row, 2), end: optionalDate(row, 3),
              comment: row.text(4), approximate: row.bool(5), importBatchID: try optionalUUID(row, 6))
    }

    static func importBatch(_ row: SQLiteStatement) throws -> ImportBatch {
        ImportBatch(id: try uuid(row, 0), source: row.text(1), fileName: row.text(2), fileSHA256: row.text(3),
                    importedAt: date(row, 4), entryCount: row.int(5))
    }

    static func uuid(_ row: SQLiteStatement, _ column: Int) throws -> UUID {
        let text = row.text(column)
        guard let id = UUID(uuidString: text) else {
            throw SQLiteError(code: SQLITE_MISMATCH, extendedCode: SQLITE_MISMATCH,
                              message: "not a UUID: \(text)", sql: row.sql)
        }
        return id
    }

    static func optionalUUID(_ row: SQLiteStatement, _ column: Int) throws -> UUID? {
        row.isNull(column) ? nil : try uuid(row, column)
    }

    static func date(_ row: SQLiteStatement, _ column: Int) -> Date {
        Date(timeIntervalSince1970: TimeInterval(row.int64(column)))
    }

    static func optionalDate(_ row: SQLiteStatement, _ column: Int) -> Date? {
        row.isNull(column) ? nil : date(row, column)
    }
}

extension SQLiteValue {
    static func uuid(_ id: UUID) -> SQLiteValue { .text(id.uuidString) }
    static func uuid(_ id: UUID?) -> SQLiteValue { id.map { .text($0.uuidString) } ?? .null }
    /// Unix seconds, with any fraction dropped.
    static func date(_ date: Date) -> SQLiteValue { .integer(Int64(date.timeIntervalSince1970.rounded(.down))) }
    static func date(_ date: Date?) -> SQLiteValue { date.map { .date($0) } ?? .null }
}
