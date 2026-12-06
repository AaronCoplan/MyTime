import Foundation
import Testing
@testable import MyTimeCore

@Suite struct StoreChangeTests {
    @Test func everySubscriberGetsEveryCommittedChangeWithItsTables() async throws {
        let store = try Store(location: .inMemory)
        var first = store.changes().makeAsyncIterator()
        var second = store.changes().makeAsyncIterator()

        let home = try await store.createType(name: "Home", parentID: nil, colorHex: nil)
        try await store.startTimer(typeID: home.id, at: t(0), exclusive: false)
        try await store.archiveType(id: home.id, at: t(60))

        let expected: [Set<StoreTable>] = [[.activityType], [.entry], [.entry, .activityType]]
        for tables in expected {
            #expect(await first.next()?.tables == tables)
            #expect(await second.next()?.tables == tables)
        }
    }

    /// Moving a running type under an idle parent starts the parent, so the one change names the
    /// entry table as well as the type table. A move refused by the closing check sends nothing.
    @Test func aMoveThatStartsTheParentReportsEntriesOnce() async throws {
        let store = try Store(location: .inMemory)
        let work = try await store.createType(name: "Work", parentID: nil, colorHex: nil)
        let old = try await store.createType(name: "Old", parentID: nil, colorHex: nil)
        let home = try await store.createType(name: "Home", parentID: nil, colorHex: nil)
        try await store.archiveType(id: old.id, at: t(0))
        try await store.startTimer(typeID: home.id, at: t(0), exclusive: false)
        var changes = store.changes().makeAsyncIterator()

        await #expect(throws: StoreError.typeIsArchived(old.id)) {
            try await store.mergeType(home.id, into: old.id, at: t(10))
        }
        try await store.setTypeParent(id: home.id, parentID: work.id)
        try await store.renameType(id: work.id, to: "Job")
        #expect(await changes.next() == StoreChange(tables: [.activityType, .entry]))
        #expect(await changes.next() == StoreChange(tables: [.activityType]))
    }

    @Test func aWriteThatChangesNothingSendsNothing() async throws {
        let store = try Store(location: .inMemory)
        let home = try await store.createType(name: "Home", parentID: nil, colorHex: nil)
        var changes = store.changes().makeAsyncIterator()
        try await store.stopTimer(typeID: home.id, at: t(0))          // not running
        try await store.setTypeParent(id: home.id, parentID: nil)     // already top level
        try await store.renameType(id: home.id, to: "House")
        #expect(await changes.next() == StoreChange(tables: [.activityType]))
    }

    @Test func aFailedWriteLeavesNoPartialWriteAndSendsNothing() async throws {
        let store = try Store(location: .inMemory)
        var changes = store.changes().makeAsyncIterator()
        let work = try await store.createType(name: "Work", parentID: nil, colorHex: nil)
        _ = await changes.next()

        // Lines 2 and 3 create types and entries; line 4 is refused. Everything must roll back.
        let rows = [
            CSVEntryRow(line: 2, id: nil, typeName: "Reading", parentName: nil, start: t(0), end: t(10),
                        comment: "", approximate: false),
            CSVEntryRow(line: 3, id: nil, typeName: "Coding", parentName: "Work", start: t(20), end: t(30),
                        comment: "", approximate: false),
            CSVEntryRow(line: 4, id: nil, typeName: "Coding", parentName: nil, start: t(50), end: t(40),
                        comment: "", approximate: false),
        ]
        await #expect(throws: StoreError.csvRow(line: 4, .endBeforeStart)) { try await store.applyCSVImport(rows) }
        #expect(try await store.allEntries().isEmpty)
        #expect(try await store.allTypes().map(\.id) == [work.id])

        // The next event is the next successful write, so the failed one emitted nothing.
        try await store.renameType(id: work.id, to: "Job")
        #expect(await changes.next() == StoreChange(tables: [.activityType]))
        #expect(try await store.withConnection { $0.isInTransaction } == false)
    }

    @Test func aDatabaseRuleViolationRollsBackTheWholeWrite() async throws {
        let store = try Store(location: .inMemory)
        let home = try await store.createType(name: "Home", parentID: nil, colorHex: nil)
        var changes = store.changes().makeAsyncIterator()
        // An import whose last entry ends before it starts gets past the store's own checks and is
        // stopped by the schema's CHECK after the batch, a type and other entries were inserted.
        let imp = ATimeLoggerImport(
            fileName: "x.csv", fileSHA256: "00", lineCount: 3,
            types: [.init(name: "Gym", entryCount: 2, totalSeconds: 60, suggestedParentName: nil)],
            entries: [.init(typeName: "Gym", start: t(0), end: t(60), comment: ""),
                      .init(typeName: "Gym", start: t(100), end: t(90), comment: "")],
            firstDay: nil, lastDay: nil, crossMidnightCount: 0, dateMismatchCount: 0)
        do {
            _ = try await store.applyATimeLoggerImport(imp, parents: [:], at: t(1000))
            Issue.record("expected failure")
        } catch StoreError.database(let error) {
            #expect(error.isConstraintViolation)
        }
        #expect(try await store.allTypes().map(\.id) == [home.id])
        #expect(try await store.allEntries().isEmpty)
        #expect(try await store.importBatches().isEmpty)
        try await store.renameType(id: home.id, to: "House")
        #expect(await changes.next() == StoreChange(tables: [.activityType]))
    }

    @Test func streamsFinishWhenTheStoreIsReleased() async throws {
        var store: Store? = try Store(location: .inMemory)
        let stream = try #require(store).changes()
        store = nil
        var iterator = stream.makeAsyncIterator()
        #expect(await iterator.next() == nil)
    }
}
