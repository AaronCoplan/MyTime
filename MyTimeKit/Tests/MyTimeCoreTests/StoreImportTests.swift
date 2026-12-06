import Foundation
import Testing
@testable import MyTimeCore

/// Synthetic aTimeLogger import: `entries` are (type name, start offset, length) in seconds.
private func makeImport(sha: String = "a1b2", _ entries: [(String, Int, Int)]) -> ATimeLoggerImport {
    let placed = entries.map { ATimeLoggerImport.PlacedEntry(typeName: $0.0, start: t($0.1), end: t($0.1 + $0.2), comment: "c") }
    let names = Dictionary(grouping: placed, by: \.typeName)
    let types = names.map { name, list in
        ATimeLoggerImport.TypeSummary(name: name, entryCount: list.count,
                                      totalSeconds: list.reduce(0) { $0 + Int($1.end.timeIntervalSince($1.start)) },
                                      suggestedParentName: nil)
    }.sorted { $0.entryCount > $1.entryCount }
    return ATimeLoggerImport(fileName: "export.csv", fileSHA256: sha, lineCount: entries.count + 1, types: types,
                             entries: placed, firstDay: nil, lastDay: nil, crossMidnightCount: 0, dateMismatchCount: 0)
}

@Suite struct StoreATimeLoggerImportTests {
    @Test func importThenUndoRestoresThePreviousState() async throws {
        let store = try Store(location: .inMemory)
        let work = try await store.createType(name: "Work", parentID: nil, colorHex: nil)
        let mine = try await store.createEntry(typeID: work.id, start: t(-100), end: t(-50), comment: "mine")
        let before = try await store.allTypes()

        let imp = makeImport([("work", 0, 60), ("Coding @ Work", 0, 30), ("Reading", 100, 40), ("Gym", 200, 50)])
        let parents = ["Coding @ Work": "Work", "gym": "Sport", "Work": "Reading"]
        let batch = try await store.applyATimeLoggerImport(imp, parents: parents, at: t(5000).addingTimeInterval(0.5))
        #expect(batch.source == "atimelogger")
        #expect(batch.entryCount == 4)
        #expect(batch.importedAt == t(5000))
        #expect(try await store.importBatches() == [batch])

        let types = try await store.allTypes()
        func type(_ name: String) throws -> ActivityType { try #require(types.first { $0.name == name }) }
        #expect(types.count == 5)
        #expect(try type("Work").parentID == nil)              // existing: `parents` does not apply
        #expect(try type("Coding @ Work").parentID == work.id)
        #expect(try type("Gym").parentID == type("Sport").id)  // parent created by the import
        #expect(try type("Reading").parentID == nil)

        let imported = try await store.allEntries().filter { $0.importBatchID == batch.id }
        #expect(imported.count == 4)
        #expect(imported.allSatisfy { $0.approximate && $0.comment == "c" })
        #expect(imported.filter { $0.typeID == work.id }.count == 1)

        // A type the import created but that has since gained an entry of the user's survives undo.
        let reading = try type("Reading")
        _ = try await store.createEntry(typeID: reading.id, start: t(9000), end: t(9100), comment: "")

        try await store.undoImport(batchID: batch.id)
        let after = try await store.allTypes()
        #expect(Set(after.map(\.id)) == Set(before.map(\.id) + [reading.id]))
        #expect(try await store.allEntries().map(\.id).contains(mine.id))
        #expect(try await store.allEntries().count == 2)
        #expect(try await store.importBatches().isEmpty)
        #expect(try await store.integrityCheck())
        await #expect(throws: StoreError.importBatchNotFound(batch.id)) { try await store.undoImport(batchID: batch.id) }
    }

    @Test func undoRemovesEveryTypeTheBatchCreated() async throws {
        let store = try Store(location: .inMemory)
        let existing = try await store.createType(name: "Existing", parentID: nil, colorHex: nil)
        let batch = try await store.applyATimeLoggerImport(
            makeImport([("Parent", 0, 10), ("Child", 0, 5), ("Existing", 20, 5)]),
            parents: ["Child": "Parent"], at: t(100))
        #expect(try await store.allTypes().count == 3)
        try await store.undoImport(batchID: batch.id)
        #expect(try await store.allTypes() == [existing])
        #expect(try await store.allEntries().isEmpty)
    }

    @Test func theSameFileIsRefusedTheSecondTime() async throws {
        let store = try Store(location: .inMemory)
        let imp = makeImport([("Work", 0, 60)])
        let batch = try await store.applyATimeLoggerImport(imp, parents: [:], at: t(100))
        await #expect(throws: StoreError.fileAlreadyImported(batch)) {
            try await store.applyATimeLoggerImport(imp, parents: [:], at: t(200))
        }
        #expect(try await store.allEntries().count == 1)
        // After an undo the file may be imported again.
        try await store.undoImport(batchID: batch.id)
        _ = try await store.applyATimeLoggerImport(imp, parents: [:], at: t(300))
    }

    @Test func parentsThatWouldNestTwoLevelsAreRefused() async throws {
        let store = try Store(location: .inMemory)
        await #expect(throws: StoreError.wouldNestMoreThanOneLevel) {
            try await store.applyATimeLoggerImport(makeImport([("A", 0, 10), ("B", 0, 10), ("C", 0, 10)]),
                                                   parents: ["A": "B", "B": "C"], at: t(0))
        }
        #expect(try await store.allTypes().isEmpty)
        #expect(try await store.importBatches().isEmpty)
    }

    @Test func tenThousandEntriesImportInOneTransaction() async throws {
        let dir = try TemporaryDirectory()
        let store = try Store(location: .file(dir.file("data.sqlite")))
        var changes = store.changes().makeAsyncIterator()
        let names = (0..<12).map { "Type \($0)" }
        let rows = (0..<10_000).map { i in (names[i % names.count], i * 100, 60) }
        let clock = ContinuousClock()
        let started = clock.now
        let batch = try await store.applyATimeLoggerImport(makeImport(rows), parents: [:], at: t(0))
        let elapsed = clock.now - started
        #expect(batch.entryCount == 10_000)
        #expect(try await store.allEntries().count == 10_000)
        #expect(await changes.next() == StoreChange(tables: [.importBatch, .activityType, .entry]))
        #expect(elapsed < .seconds(5), "took \(elapsed)")
        let undoStart = clock.now
        try await store.undoImport(batchID: batch.id)
        #expect(clock.now - undoStart < .seconds(5))
        #expect(try await store.allEntries().isEmpty)
    }
}

@Suite struct StoreCSVImportTests {
    private func row(_ line: Int, id: UUID? = nil, _ type: String, parent: String? = nil, _ start: Int, _ end: Int?,
                     comment: String = "", approximate: Bool = false) -> CSVEntryRow {
        CSVEntryRow(line: line, id: id, typeName: type, parentName: parent, start: t(start), end: end.map(t),
                    comment: comment, approximate: approximate)
    }

    @Test func insertUpdateAndUnchangedCounts() async throws {
        let store = try Store(location: .inMemory)
        let work = try await store.createType(name: "Work", parentID: nil, colorHex: nil)
        let same = try await store.createEntry(typeID: work.id, start: t(0), end: t(10), comment: "same")
        let edited = try await store.createEntry(typeID: work.id, start: t(20), end: t(30), comment: "old")
        let knownNewID = UUID()

        let rows = [
            row(2, id: same.id, "WORK", parent: "Ignored", 0, 10, comment: "same"),
            row(3, id: edited.id, "Work", 20, 30, comment: "new"),
            row(4, id: knownNewID, "Coding", parent: "Dev", 40, 50),
            row(5, "Coding", 60, nil, approximate: true),
            row(6, "Work", 70, 80),
        ]
        var changes = store.changes().makeAsyncIterator()
        let preview = try await store.previewCSVImport(rows)
        let expected = CSVImportOutcome(newEntries: 3, updatedEntries: 1, unchangedEntries: 1,
                                        newTypeNames: ["Dev", "Coding"])
        #expect(preview == expected)
        #expect(try await store.allEntries().count == 2)
        #expect(try await store.allTypes().count == 1)

        let applied = try await store.applyCSVImport(rows)
        #expect(applied == expected)
        // The preview sent nothing: the first event is the apply.
        #expect(await changes.next() == StoreChange(tables: [.activityType, .entry]))

        let types = try await store.allTypes()
        let dev = try #require(types.first { $0.name == "Dev" })
        let coding = try #require(types.first { $0.name == "Coding" })
        #expect(coding.parentID == dev.id)
        #expect(types.first { $0.name == "Work" }?.parentID == nil)
        #expect(try await store.entry(id: edited.id)?.comment == "new")
        let inserted = try #require(try await store.entry(id: knownNewID))
        #expect(inserted.typeID == coding.id && inserted.end == t(50) && inserted.importBatchID == nil)
        #expect(try await store.runningEntries().filter { $0.typeID == coding.id }.map(\.approximate) == [true])

        let again = try await store.applyCSVImport(Array(rows.prefix(3)))
        #expect(again == CSVImportOutcome(newEntries: 0, updatedEntries: 0, unchangedEntries: 3, newTypeNames: []))
    }

    @Test func rowProblemsNameTheLineAndRollBackEverything() async throws {
        let store = try Store(location: .inMemory)
        let work = try await store.createType(name: "Work", parentID: nil, colorHex: nil)
        let coding = try await store.createType(name: "Coding", parentID: work.id, colorHex: nil)

        await #expect(throws: StoreError.csvRow(line: 3, .wouldNestMoreThanOneLevel)) {
            try await store.applyCSVImport([row(2, "New", 0, 10), row(3, "Swift", parent: "coding", 0, 10)])
        }
        await #expect(throws: StoreError.csvRow(line: 7, .typeAlreadyRunning(coding.id))) {
            try await store.previewCSVImport([row(6, "Coding", 0, nil), row(7, "Coding", 5, nil)])
        }
        await #expect(throws: StoreError.csvRow(line: 2, .wouldNestMoreThanOneLevel)) {
            try await store.applyCSVImport([row(2, "Loop", parent: "loop", 0, 10)])
        }
        #expect(try await store.allTypes().count == 2)
        #expect(try await store.allEntries().isEmpty)
    }
}
