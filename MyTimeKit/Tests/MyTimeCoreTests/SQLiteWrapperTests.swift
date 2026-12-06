import Foundation
import SQLite3
import Testing
@testable import MyTimeCore

private struct Boom: Error {}

@Suite struct SQLiteWrapperTests {
    @Test func textRoundTripsIncludingEmptyUnicodeAndEmbeddedNul() throws {
        let db = try SQLiteConnection(location: .inMemory)
        try db.execute("CREATE TABLE t (v TEXT) STRICT")
        let values = ["", "plain", "Kaffee ☕️ naïve", "a\u{0}b", "comma, \"quote\"\nnewline"]
        let insert = try db.prepare("INSERT INTO t (v) VALUES (?)")
        for value in values { try insert.run([.text(value)]) }
        insert.finalize()
        let read = try db.query("SELECT v FROM t ORDER BY rowid") { $0.optionalText(0) }
        #expect(read == values)
        // An empty string must be stored as '' and not as NULL.
        #expect(try db.scalarInt("SELECT count(*) FROM t WHERE v IS NULL") == 0)
    }

    @Test func nullIntegerAndBlobBindings() throws {
        let db = try SQLiteConnection(location: .inMemory)
        try db.execute("CREATE TABLE t (i INTEGER, b BLOB, n TEXT)")
        try db.run("INSERT INTO t VALUES (?, ?, ?)", [.integer(Int64.max), .blob(Data([0, 1, 2])), nil])
        let row = try db.query("SELECT i, b, n FROM t") { ($0.int64(0), $0.blob(1), $0.optionalText(2)) }
        #expect(row.first?.0 == Int64.max)
        #expect(row.first?.1 == Data([0, 1, 2]))
        #expect(row.first?.2 == nil)
    }

    @Test func errorCarriesCodesMessageAndSQL() throws {
        let db = try SQLiteConnection(location: .inMemory)
        try db.execute("CREATE TABLE t (v INTEGER NOT NULL CHECK (v > 0))")
        let sql = "INSERT INTO t (v) VALUES (?)"
        do {
            try db.run(sql, [.integer(-1)])
            Issue.record("expected a constraint error")
        } catch let error as SQLiteError {
            #expect(error.code == SQLITE_CONSTRAINT)
            #expect(error.extendedCode == SQLITE_CONSTRAINT_CHECK)
            #expect(error.message.contains("CHECK constraint failed"))
            #expect(error.sql == sql)
        }
        #expect(throws: SQLiteError.self) { try db.run("SELEKT 1") }
    }

    @Test func prepareRefusesMoreThanOneStatement() throws {
        let db = try SQLiteConnection(location: .inMemory)
        #expect(throws: SQLiteError.self) { _ = try db.prepare("SELECT 1; SELECT 2") }
        _ = try db.prepare("SELECT 1;  ")
    }

    @Test func wrongParameterCountIsAnError() throws {
        let db = try SQLiteConnection(location: .inMemory)
        #expect(throws: SQLiteError.self) { try db.run("SELECT ?, ?", [1]) }
    }

    @Test func preparedStatementIsReusable() throws {
        let db = try SQLiteConnection(location: .inMemory)
        try db.execute("CREATE TABLE t (v INTEGER)")
        try db.withStatement("INSERT INTO t VALUES (?)") { statement in
            for i in 0..<100 { try statement.run([.int(i)]) }
        }
        #expect(try db.scalarInt("SELECT sum(v) FROM t") == 4950)
    }

    @Test func transactionRollsBackWhenBodyThrows() throws {
        let db = try SQLiteConnection(location: .inMemory)
        try db.execute("CREATE TABLE t (v INTEGER)")
        #expect(throws: Boom.self) {
            _ = try db.immediateTransaction {
                try db.run("INSERT INTO t VALUES (1)")
                throw Boom()
            }
        }
        #expect(!db.isInTransaction)
        #expect(try db.scalarInt("SELECT count(*) FROM t") == 0)
    }

    @Test func dryRunLeavesNothingBehind() throws {
        let db = try SQLiteConnection(location: .inMemory)
        try db.execute("CREATE TABLE t (v INTEGER)")
        let seen = try db.dryRun {
            try db.run("INSERT INTO t VALUES (1)")
            return try db.scalarInt("SELECT count(*) FROM t")
        }
        #expect(seen == 1)
        #expect(try db.scalarInt("SELECT count(*) FROM t") == 0)
        #expect(db.changeTracker.takeCommitted().isEmpty)
    }

    @Test func changedTablesAreReportedOnlyAfterCommit() throws {
        let db = try SQLiteConnection(location: .inMemory)
        try db.execute("""
            PRAGMA foreign_keys = ON;
            CREATE TABLE p (id INTEGER PRIMARY KEY);
            CREATE TABLE c (id INTEGER PRIMARY KEY, p INTEGER NOT NULL REFERENCES p(id));
            CREATE TABLE other (v INTEGER);
            """)
        _ = db.changeTracker.takeCommitted()

        let ok = try db.immediateTransaction {
            try db.run("INSERT INTO p VALUES (1)")
            try db.run("INSERT INTO c VALUES (1, 1)")
        }
        #expect(ok.tables == ["p", "c"])

        // The update hook fires for the rejected insert; the rollback must discard it.
        #expect(throws: SQLiteError.self) {
            _ = try db.immediateTransaction {
                try db.run("INSERT INTO other VALUES (1)")
                try db.run("INSERT INTO c VALUES (2, 99)")
            }
        }
        #expect(db.changeTracker.takeCommitted().isEmpty)
        #expect(db.changeTracker.pending.isEmpty)
    }

    @Test func sixtyFourBitIntegersRoundTrip() throws {
        let db = try SQLiteConnection(location: .inMemory)
        try db.execute("CREATE TABLE t (v INTEGER)")
        for value in [Int64.max, Int64.min, Int64(Int32.max) + 1, -1] { try db.run("INSERT INTO t VALUES (?)", [.integer(value)]) }
        #expect(try db.query("SELECT v FROM t ORDER BY rowid") { $0.int64(0) }
                == [Int64.max, Int64.min, Int64(Int32.max) + 1, -1])
    }

    @Test func failingCommitRollsBackAndReportsNothing() throws {
        let db = try makeSchemaConnection()
        _ = db.changeTracker.takeCommitted()
        // A deferred foreign key is checked by COMMIT itself, so it is COMMIT that fails here.
        #expect(throws: SQLiteError.self) {
            _ = try db.immediateTransaction {
                try db.execute("PRAGMA defer_foreign_keys = ON")
                try db.run("INSERT INTO import_batch VALUES ('B', 's', 'f', 'h', 0, 0)")
                try db.run("INSERT INTO entry (id, type_id, start_at) VALUES ('E', 'NO SUCH TYPE', 0)")
            }
        }
        #expect(!db.isInTransaction)
        #expect(try db.scalarInt("SELECT count(*) FROM entry") == 0)
        #expect(try db.scalarInt("SELECT count(*) FROM import_batch") == 0)
        #expect(db.changeTracker.takeCommitted().isEmpty)

        let next = try db.immediateTransaction {
            try db.run("INSERT INTO import_batch VALUES ('B', 's', 'f', 'h', 0, 0)")
        }
        #expect(next.tables == ["import_batch"])
    }

    /// Stands in for a ROLLBACK that failed and left SQLite's transaction open: the next
    /// transaction closes it instead of trapping, and the stale work is not committed.
    @Test func aTransactionLeftOpenIsRolledBackByTheNextOne() throws {
        let db = try SQLiteConnection(location: .inMemory)
        try db.execute("CREATE TABLE t (v INTEGER)")
        try db.execute("BEGIN; INSERT INTO t VALUES (1);")
        #expect(db.isInTransaction)
        let result = try db.immediateTransaction { try db.run("INSERT INTO t VALUES (2)") }
        #expect(result.tables == ["t"])
        #expect(!db.isInTransaction)
        #expect(try db.query("SELECT v FROM t") { $0.int(0) } == [2])
    }

    @Test func backupCopiesEveryRow() throws {
        let dir = try TemporaryDirectory()
        let source = try SQLiteConnection(location: .inMemory)
        try source.execute("CREATE TABLE t (v TEXT); INSERT INTO t VALUES ('a'), ('b');")
        do {
            let destination = try SQLiteConnection(location: .file(dir.file("copy.sqlite")))
            try source.backup(into: destination)
        }
        let reopened = try SQLiteConnection(location: .file(dir.file("copy.sqlite")), readOnly: true)
        #expect(try reopened.query("SELECT v FROM t ORDER BY v") { $0.text(0) } == ["a", "b"])
    }
}
