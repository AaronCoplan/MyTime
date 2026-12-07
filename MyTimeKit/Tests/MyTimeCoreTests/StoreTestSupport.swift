import Foundation
import Testing
@testable import MyTimeCore

/// A unique directory under the system temp dir, removed when the value is released.
final class TemporaryDirectory {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory
            .appending(path: "MyTimeCoreTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    func file(_ name: String) -> URL { url.appending(path: name, directoryHint: .notDirectory) }

    deinit { try? FileManager.default.removeItem(at: url) }
}

/// A migrated in-memory database, for tests that go around the store.
func makeSchemaConnection() throws -> SQLiteConnection {
    let db = try SQLiteConnection(location: .inMemory)
    try Schema.configure(db)
    try Schema.migrate(db)
    return db
}

/// Checks the timer rules on the store's current state: at most one running entry per type, every
/// running child has a running parent, and no archived type is running.
func expectTimerRules(_ store: Store, _ label: String = "",
                      sourceLocation: SourceLocation = #_sourceLocation) async throws {
    let types = Dictionary(uniqueKeysWithValues: try await store.allTypes().map { ($0.id, $0) })
    let running = try await store.runningEntries()
    let runningTypes = Set(running.map(\.typeID))
    #expect(runningTypes.count == running.count, "\(label): a type runs twice", sourceLocation: sourceLocation)
    for typeID in runningTypes {
        let name = types[typeID]?.name ?? typeID.uuidString
        if let parent = types[typeID]?.parentID {
            #expect(runningTypes.contains(parent), "\(label): \(name) runs without its parent",
                    sourceLocation: sourceLocation)
        }
        #expect(types[typeID]?.isArchived == false, "\(label): archived \(name) is running",
                sourceLocation: sourceLocation)
    }
}

/// Whole-second instants relative to a fixed, arbitrary base, so tests read as offsets.
func t(_ seconds: Int) -> Date { Date(timeIntervalSince1970: 1_800_000_000 + Double(seconds)) }

// SQLite's extended result codes are function-like macros that Swift does not import.
let SQLITE_CONSTRAINT_CHECK: Int32 = 19 | (1 << 8)
let SQLITE_CONSTRAINT_FOREIGNKEY: Int32 = 19 | (3 << 8)
let SQLITE_CONSTRAINT_NOTNULL: Int32 = 19 | (5 << 8)
let SQLITE_CONSTRAINT_PRIMARYKEY: Int32 = 19 | (6 << 8)
let SQLITE_CONSTRAINT_TRIGGER: Int32 = 19 | (7 << 8)
let SQLITE_CONSTRAINT_UNIQUE: Int32 = 19 | (8 << 8)
let SQLITE_CONSTRAINT_DATATYPE: Int32 = 19 | (12 << 8)
