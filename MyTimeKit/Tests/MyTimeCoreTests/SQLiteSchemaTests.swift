import Foundation
import SQLite3
import Testing
@testable import MyTimeCore

/// Every rule in schema version 1, checked with raw SQL so no store code is involved.
@Suite struct SQLiteSchemaTests {
    let db: SQLiteConnection

    init() throws {
        db = try makeSchemaConnection()
        try db.execute("""
            INSERT INTO import_batch VALUES ('B1', 'atimelogger', 'f.csv', 'abc', 0, 0);
            INSERT INTO activity_type (id, name, parent_id, color) VALUES ('WORK', 'Work', NULL, '#2456C2');
            INSERT INTO activity_type (id, name, parent_id, color) VALUES ('CODE', 'Coding', 'WORK', '#E8892A');
            INSERT INTO activity_type (id, name, parent_id, color) VALUES ('HOME', 'Home', NULL, '#0F8F84');
            INSERT INTO entry (id, type_id, start_at, end_at) VALUES ('E1', 'WORK', 100, 200);
            """)
    }

    private func expectRejected(_ sql: String, _ extended: Int32, message: String? = nil,
                                sourceLocation: SourceLocation = #_sourceLocation) {
        do {
            try db.execute(sql)
            Issue.record("accepted: \(sql)", sourceLocation: sourceLocation)
        } catch let error as SQLiteError {
            #expect(error.extendedCode == extended, "\(error)", sourceLocation: sourceLocation)
            if let message {
                #expect(error.message.contains(message), "\(error)", sourceLocation: sourceLocation)
            }
        } catch {
            Issue.record("unexpected \(error)", sourceLocation: sourceLocation)
        }
    }

    private static let nesting = "activity types nest only one level"

    /// SQLite reports ON DELETE RESTRICT with the trigger extended code and a foreign key message.
    private func expectRestricted(_ sql: String, sourceLocation: SourceLocation = #_sourceLocation) {
        expectRejected(sql, SQLITE_CONSTRAINT_TRIGGER, message: "FOREIGN KEY constraint failed",
                       sourceLocation: sourceLocation)
    }

    @Test func headerIdentifiesTheDatabase() throws {
        #expect(try db.applicationID == 1_299_797_097)
        #expect(try db.userVersion == 1)
    }

    @Test func typeNameMustNotBeBlank() {
        expectRejected("INSERT INTO activity_type (id, name, color) VALUES ('X', '', '#000000')", SQLITE_CONSTRAINT_CHECK)
        expectRejected("INSERT INTO activity_type (id, name, color) VALUES ('X', '   ', '#000000')", SQLITE_CONSTRAINT_CHECK)
        expectRejected("INSERT INTO activity_type (id, name, color) VALUES ('X', NULL, '#000000')", SQLITE_CONSTRAINT_NOTNULL)
        expectRejected("UPDATE activity_type SET name = ' ' WHERE id = 'WORK'", SQLITE_CONSTRAINT_CHECK)
    }

    @Test func typeNameIsUniqueIgnoringCase() {
        expectRejected("INSERT INTO activity_type (id, name, color) VALUES ('X', 'WORK', '#000000')", SQLITE_CONSTRAINT_UNIQUE)
        expectRejected("UPDATE activity_type SET name = 'home' WHERE id = 'WORK'", SQLITE_CONSTRAINT_UNIQUE)
    }

    @Test func typeIdIsUnique() {
        expectRejected("INSERT INTO activity_type (id, name, color) VALUES ('WORK', 'Other', '#000000')", SQLITE_CONSTRAINT_PRIMARYKEY)
    }

    @Test func typeCannotBeItsOwnParent() {
        expectRejected("UPDATE activity_type SET parent_id = 'HOME' WHERE id = 'HOME'", SQLITE_CONSTRAINT_CHECK)
    }

    @Test func parentMustExist() {
        expectRejected("INSERT INTO activity_type (id, name, parent_id, color) VALUES ('X', 'X', 'NOPE', '#000000')",
                       SQLITE_CONSTRAINT_FOREIGNKEY)
    }

    @Test func insertingAGrandchildIsRejected() {
        expectRejected("INSERT INTO activity_type (id, name, parent_id, color) VALUES ('X', 'X', 'CODE', '#000000')",
                       SQLITE_CONSTRAINT_TRIGGER, message: Self.nesting)
    }

    @Test func reparentingUnderAChildIsRejected() {
        expectRejected("UPDATE activity_type SET parent_id = 'CODE' WHERE id = 'HOME'", SQLITE_CONSTRAINT_TRIGGER, message: Self.nesting)
    }

    @Test func givingAParentToATypeWithChildrenIsRejected() {
        expectRejected("UPDATE activity_type SET parent_id = 'HOME' WHERE id = 'WORK'", SQLITE_CONSTRAINT_TRIGGER, message: Self.nesting)
    }

    @Test func validReparentingIsAccepted() throws {
        try db.execute("UPDATE activity_type SET parent_id = 'HOME' WHERE id = 'CODE'")
        try db.execute("UPDATE activity_type SET parent_id = NULL WHERE id = 'CODE'")
    }

    @Test func typeWithChildrenOrEntriesCannotBeDeleted() {
        expectRestricted("DELETE FROM activity_type WHERE id = 'WORK'")
        expectRestricted("DELETE FROM activity_type WHERE id IN ('HOME', 'CODE', 'WORK')")
    }

    @Test func typeWithEntriesCannotBeDeleted() throws {
        try db.execute("INSERT INTO entry (id, type_id, start_at, end_at) VALUES ('E2', 'HOME', 100, 200)")
        expectRestricted("DELETE FROM activity_type WHERE id = 'HOME'")
    }

    @Test func entryTypeMustExist() {
        expectRejected("INSERT INTO entry (id, type_id, start_at) VALUES ('E2', 'NOPE', 0)", SQLITE_CONSTRAINT_FOREIGNKEY)
        expectRejected("INSERT INTO entry (id, type_id, start_at) VALUES ('E2', NULL, 0)", SQLITE_CONSTRAINT_NOTNULL)
        expectRejected("UPDATE entry SET type_id = 'NOPE' WHERE id = 'E1'", SQLITE_CONSTRAINT_FOREIGNKEY)
    }

    @Test func entryIdIsUnique() {
        expectRejected("INSERT INTO entry (id, type_id, start_at, end_at) VALUES ('E1', 'HOME', 0, 1)", SQLITE_CONSTRAINT_PRIMARYKEY)
    }

    @Test func entryCannotEndBeforeItStarts() throws {
        expectRejected("INSERT INTO entry (id, type_id, start_at, end_at) VALUES ('E2', 'HOME', 100, 99)", SQLITE_CONSTRAINT_CHECK)
        expectRejected("UPDATE entry SET end_at = 99 WHERE id = 'E1'", SQLITE_CONSTRAINT_CHECK)
        try db.execute("INSERT INTO entry (id, type_id, start_at, end_at) VALUES ('E3', 'HOME', 100, 100)")
    }

    @Test func approximateIsZeroOrOne() {
        expectRejected("INSERT INTO entry (id, type_id, start_at, end_at, approximate) VALUES ('E2', 'HOME', 0, 1, 2)",
                       SQLITE_CONSTRAINT_CHECK)
    }

    @Test func atMostOneRunningEntryPerType() throws {
        try db.execute("INSERT INTO entry (id, type_id, start_at) VALUES ('R1', 'HOME', 300)")
        expectRejected("INSERT INTO entry (id, type_id, start_at) VALUES ('R2', 'HOME', 400)", SQLITE_CONSTRAINT_UNIQUE)
        expectRejected("UPDATE entry SET type_id = 'HOME', end_at = NULL WHERE id = 'E1'", SQLITE_CONSTRAINT_UNIQUE)
        // Other types and finished entries are unaffected.
        try db.execute("""
            INSERT INTO entry (id, type_id, start_at) VALUES ('R3', 'WORK', 300);
            INSERT INTO entry (id, type_id, start_at, end_at) VALUES ('F1', 'HOME', 0, 10);
            """)
    }

    @Test func columnsAreStrictlyTyped() {
        expectRejected("INSERT INTO entry (id, type_id, start_at) VALUES ('E2', 'HOME', 'noon')", SQLITE_CONSTRAINT_DATATYPE)
        // Fractional seconds cannot sneak in: stored times are whole seconds.
        expectRejected("INSERT INTO entry (id, type_id, start_at) VALUES ('E2', 'HOME', 1.5)", SQLITE_CONSTRAINT_DATATYPE)
        expectRejected("UPDATE activity_type SET archived_at = 2.25 WHERE id = 'HOME'", SQLITE_CONSTRAINT_DATATYPE)
    }

    @Test func entryBatchMustExistAndBlocksBatchDeletion() throws {
        expectRejected("INSERT INTO entry (id, type_id, start_at, end_at, import_batch_id) VALUES ('E2', 'HOME', 0, 1, 'NOPE')",
                       SQLITE_CONSTRAINT_FOREIGNKEY)
        try db.execute("INSERT INTO entry (id, type_id, start_at, end_at, import_batch_id) VALUES ('E2', 'HOME', 0, 1, 'B1')")
        expectRestricted("DELETE FROM import_batch WHERE id = 'B1'")
    }

    @Test func deletingABatchForgetsWhichTypesItCreated() throws {
        try db.execute("""
            INSERT INTO activity_type (id, name, color, created_by_batch_id) VALUES ('IMP', 'Imported', '#000000', 'B1');
            DELETE FROM import_batch WHERE id = 'B1';
            """)
        #expect(try db.scalarText("SELECT created_by_batch_id FROM activity_type WHERE id = 'IMP'") == nil)
        #expect(try db.scalarInt("SELECT count(*) FROM activity_type WHERE id = 'IMP'") == 1)
    }

    @Test func typeBatchMustExist() {
        expectRejected("INSERT INTO activity_type (id, name, color, created_by_batch_id) VALUES ('X', 'X', '#000000', 'NOPE')",
                       SQLITE_CONSTRAINT_FOREIGNKEY)
    }

    @Test func fileIsImportedAtMostOnce() {
        expectRejected("INSERT INTO import_batch VALUES ('B2', 'atimelogger', 'g.csv', 'abc', 0, 0)", SQLITE_CONSTRAINT_UNIQUE)
    }

    @Test func requiredColumnsAreRequired() {
        expectRejected("INSERT INTO activity_type (id, name) VALUES ('X', 'X')", SQLITE_CONSTRAINT_NOTNULL)
        expectRejected("INSERT INTO entry (id, type_id) VALUES ('E2', 'HOME')", SQLITE_CONSTRAINT_NOTNULL)
        expectRejected("INSERT INTO import_batch (id, source, file_name, imported_at, entry_count) VALUES ('B2', 's', 'f', 0, 0)",
                       SQLITE_CONSTRAINT_NOTNULL)
    }

    @Test func rejectedStatementRollsBackItsWholeTransaction() throws {
        // SQLite undoes only the rejected statement; the transaction wrapper must undo the rest.
        #expect(throws: SQLiteError.self) {
            _ = try db.immediateTransaction {
                try db.run("INSERT INTO entry (id, type_id, start_at, end_at) VALUES ('E2', 'HOME', 0, 1)")
                try db.run("INSERT INTO entry (id, type_id, start_at, end_at) VALUES ('E3', 'HOME', 5, 1)")
            }
        }
        #expect(try db.scalarInt("SELECT count(*) FROM entry") == 1)
    }
}

@Suite struct SQLiteMigrationTests {
    @Test func newerUserVersionIsRefusedWithoutRunningAnything() throws {
        let dir = try TemporaryDirectory()
        let url = dir.file("db.sqlite")
        do {
            let db = try SQLiteConnection(location: .file(url))
            try Schema.configure(db)
            try Schema.migrate(db)
            try db.setUserVersion(Schema.currentVersion + 1)
        }
        let db = try SQLiteConnection(location: .file(url))
        try Schema.configure(db)
        #expect(throws: StoreError.databaseTooNew(version: Schema.currentVersion + 1, supported: Schema.currentVersion)) {
            try Schema.migrate(db)
        }
        #expect(try db.userVersion == Schema.currentVersion + 1)
    }

    @Test func foreignDatabaseIsRefused() throws {
        let other = try SQLiteConnection(location: .inMemory)
        try other.execute("CREATE TABLE notes (body TEXT)")
        #expect(throws: StoreError.notAMyTimeDatabase) { try Schema.migrate(other) }

        let tagged = try SQLiteConnection(location: .inMemory)
        try tagged.setApplicationID(42)
        #expect(throws: StoreError.notAMyTimeDatabase) { try Schema.migrate(tagged) }

        // Someone else's versioned database is not "too new" and is not taken for ours either.
        for version in [1, Schema.currentVersion + 1] {
            let versioned = try SQLiteConnection(location: .inMemory)
            try versioned.execute("CREATE TABLE notes (body TEXT)")
            try versioned.setUserVersion(version)
            #expect(throws: StoreError.notAMyTimeDatabase) { try Schema.migrate(versioned) }
        }
    }

    @Test func aFailingMigrationStepLeavesTheDatabaseAsItWas() throws {
        let db = try SQLiteConnection(location: .inMemory)
        // A table named like one of ours makes the first step fail halfway through.
        try db.execute("PRAGMA application_id = \(Schema.applicationID)")
        try db.execute("CREATE TABLE entry (x)")
        #expect(throws: SQLiteError.self) { try Schema.migrate(db) }
        #expect(try db.userVersion == 0)
        #expect(try db.query("SELECT name FROM sqlite_schema ORDER BY name") { $0.text(0) } == ["entry"])
        #expect(!db.isInTransaction)
    }

    @Test func migratingTwiceIsANoOp() throws {
        let db = try makeSchemaConnection()
        try Schema.migrate(db)
        #expect(try db.userVersion == 1)
    }
}
