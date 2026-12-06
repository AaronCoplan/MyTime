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
