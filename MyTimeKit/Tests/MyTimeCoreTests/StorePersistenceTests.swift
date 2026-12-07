import Foundation
import Testing
@testable import MyTimeCore

@Suite struct StorePersistenceTests {
    @Test func fileBackedStoreUsesDurableSettings() async throws {
        let dir = try TemporaryDirectory()
        let store = try Store(location: .file(dir.file("MyTime/data.sqlite")))
        let names = ["journal_mode", "synchronous", "fullfsync", "checkpoint_fullfsync", "foreign_keys",
                     "busy_timeout", "application_id", "user_version"]
        let settings: [String: String] = try await store.withConnection { db in
            var values: [String: String] = [:]
            for name in names { values[name] = try db.scalarText("PRAGMA \(name)") }
            return values
        }
        #expect(settings == [
            "journal_mode": "wal", "synchronous": "2", "fullfsync": "1", "checkpoint_fullfsync": "1",
            "foreign_keys": "1", "busy_timeout": "2000", "application_id": "1299797097", "user_version": "1",
        ])
    }

    /// States older versions could leave behind: a running child whose parent is idle, and running
    /// entries on archived types. Left alone they make every write that runs the closing check
    /// fail; opening the database repairs them.
    @Test func openingRepairsTimersOutsideTheRules() async throws {
        let dir = try TemporaryDirectory()
        let url = dir.file("data.sqlite")
        let store = try Store(location: .file(url))
        let work = try await store.createType(name: "Work", parentID: nil, colorHex: nil)
        let coding = try await store.createType(name: "Coding", parentID: work.id, colorHex: nil)
        let old = try await store.createType(name: "Old", parentID: nil, colorHex: nil)
        let gone = try await store.createType(name: "Gone", parentID: nil, colorHex: nil)
        let goneChild = try await store.createType(name: "Gone child", parentID: gone.id, colorHex: nil)
        let home = try await store.createType(name: "Home", parentID: nil, colorHex: nil)
        try await store.startTimer(typeID: coding.id, at: t(100), exclusive: false)
        try await store.startTimer(typeID: old.id, at: t(200), exclusive: false)
        try await store.startTimer(typeID: goneChild.id, at: t(300), exclusive: false)
        try await store.withConnection { db in
            // Work's running entry deleted under its running child; Old archived while running;
            // Gone and its child archived, the child running without the parent.
            try db.run("DELETE FROM entry WHERE type_id = ?", [.uuid(work.id)])
            try db.run("DELETE FROM entry WHERE type_id = ?", [.uuid(gone.id)])
            try db.run("UPDATE activity_type SET archived_at = 5 WHERE id IN (?, ?, ?)",
                       [.uuid(old.id), .uuid(gone.id), .uuid(goneChild.id)])
        }
        await #expect(throws: StoreError.self) {
            _ = try await store.createEntry(typeID: home.id, start: t(0), end: t(10), comment: "")
        }
        let before = try await store.allEntries()

        let reopened = try Store(location: .file(url))
        try await expectTimerRules(reopened)
        let running = Dictionary(uniqueKeysWithValues: try await reopened.runningEntries().map { ($0.typeID, $0.start) })
        #expect(running == [work.id: t(100), coding.id: t(100), old.id: t(200), gone.id: t(300), goneChild.id: t(300)])
        // Only the two parent entries were added; nothing was ended or deleted.
        let after = try await reopened.allEntries()
        #expect(after.count == before.count + 2)
        #expect(Set(before).isSubset(of: Set(after)))
        let archived = try await reopened.allTypes().filter(\.isArchived)
        #expect(archived.isEmpty)
        _ = try await reopened.createEntry(typeID: home.id, start: t(0), end: t(10), comment: "")
    }

    @Test func openingASoundDatabaseWritesNothing() async throws {
        let dir = try TemporaryDirectory()
        let url = dir.file("data.sqlite")
        do {
            let store = try Store(location: .file(url))
            let work = try await store.createType(name: "Work", parentID: nil, colorHex: nil)
            let coding = try await store.createType(name: "Coding", parentID: work.id, colorHex: nil)
            let old = try await store.createType(name: "Old", parentID: nil, colorHex: nil)
            _ = try await store.createEntry(typeID: old.id, start: t(0), end: t(50), comment: "")
            try await store.archiveType(id: old.id, at: t(60))
            try await store.startTimer(typeID: coding.id, at: t(100), exclusive: false)
        }
        // data_version changes for this connection whenever another connection commits.
        let watcher = try SQLiteConnection(location: .file(url), readOnly: true)
        let version = try watcher.scalarInt("PRAGMA data_version")
        let reopened = try Store(location: .file(url))
        _ = try await reopened.allEntries()
        #expect(try watcher.scalarInt("PRAGMA data_version") == version)
    }

    /// Stands in for a ROLLBACK that failed and left SQLite's transaction open: reads must not show
    /// its rows as saved, and a backup must neither fail on its lock nor copy them.
    @Test func readsAndBackupsCloseATransactionLeftOpen() async throws {
        let dir = try TemporaryDirectory()
        let store = try Store(location: .file(dir.file("data.sqlite")))
        let home = try await store.createType(name: "Home", parentID: nil, colorHex: nil)
        let openStaleTransaction = {
            try await store.withConnection { db in
                try db.execute("BEGIN IMMEDIATE")
                try db.run("INSERT INTO entry (id, type_id, start_at, end_at) VALUES (?, ?, 0, 10)",
                           [.uuid(UUID()), .uuid(home.id)])
            }
        }

        try await openStaleTransaction()
        #expect(try await store.allEntries().isEmpty)
        #expect(try await store.withConnection { $0.isInTransaction } == false)

        try await openStaleTransaction()
        try await store.backup(to: dir.file("copy.sqlite"))
        #expect(try await store.withConnection { $0.isInTransaction } == false)
        let copy = try Store(location: .file(dir.file("copy.sqlite")))
        #expect(try await copy.allEntries().isEmpty)
        #expect(try await copy.allTypes().map(\.id) == [home.id])
    }

    @Test func reopeningAFileBackedStoreKeepsTheData() async throws {
        let dir = try TemporaryDirectory()
        let url = dir.file("data.sqlite")
        var types: [ActivityType] = []
        var entries: [Entry] = []
        do {
            let store = try Store(location: .file(url))
            let work = try await store.createType(name: "Work", parentID: nil, colorHex: nil)
            _ = try await store.createType(name: "Coding", parentID: work.id, colorHex: "#E8892A")
            _ = try await store.createEntry(typeID: work.id, start: t(0), end: t(3600), comment: "line one\nline two")
            try await store.startTimer(typeID: work.id, at: t(4000), exclusive: false)
            types = try await store.allTypes()
            entries = try await store.allEntries()
        }
        let reopened = try Store(location: .file(url))
        #expect(Set(try await reopened.allTypes()) == Set(types))
        #expect(try await reopened.allEntries() == entries)
        #expect(try await reopened.integrityCheck())
    }

    @Test func aNewerDatabaseIsRefused() async throws {
        let dir = try TemporaryDirectory()
        let url = dir.file("data.sqlite")
        do {
            let store = try Store(location: .file(url))
            try await store.withConnection { try $0.setUserVersion(Schema.currentVersion + 1) }
        }
        #expect(throws: StoreError.databaseTooNew(version: Schema.currentVersion + 1, supported: Schema.currentVersion)) {
            _ = try Store(location: .file(url))
        }
    }

    @Test func someOtherSQLiteFileIsRefused() throws {
        let dir = try TemporaryDirectory()
        let url = dir.file("other.sqlite")
        do {
            let db = try SQLiteConnection(location: .file(url))
            try db.execute("CREATE TABLE notes (body TEXT)")
        }
        #expect(throws: StoreError.notAMyTimeDatabase) { _ = try Store(location: .file(url)) }
        // Refused before any setting was written to it.
        let mode = try SQLiteConnection(location: .file(url), readOnly: true).scalarText("PRAGMA journal_mode")
        #expect(mode == "delete")
    }

    @Test func integrityCheckPassesOnAFreshStore() async throws {
        let store = try Store(location: .inMemory)
        #expect(try await store.integrityCheck())
    }
}
