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

    @Test func newTypesTakeColorsInTheOrderTheFileListsThem() async throws {
        let store = try Store(location: .inMemory)
        // Listed most used first: Work, then its child, then In House. The child has to be
        // inserted after both top-level types, but it still gets the second color.
        let imp = makeImport([
            ("Work", 0, 10), ("Work", 20, 10), ("Work", 40, 10),
            ("Coding @ Work", 0, 5), ("Coding @ Work", 20, 5),
            ("In House", 100, 10),
        ])
        #expect(imp.types.map(\.name) == ["Work", "Coding @ Work", "In House"])
        _ = try await store.applyATimeLoggerImport(imp, parents: ["Coding @ Work": "Work"], at: t(0))

        let colors = Dictionary(uniqueKeysWithValues: try await store.allTypes().map { ($0.name, $0.colorHex) })
        #expect(colors == ["Work": "#2456C2", "Coding @ Work": "#E8892A", "In House": "#0F8F84"])
    }

    @Test func importedTypesAvoidColorsAlreadyInUse() async throws {
        let store = try Store(location: .inMemory)
        _ = try await store.createType(name: "Reading", parentID: nil, colorHex: "#2456C2")
        _ = try await store.applyATimeLoggerImport(makeImport([("Work", 0, 10)]), parents: [:], at: t(0))
        let work = try await store.allTypes().first { $0.name == "Work" }
        #expect(work?.colorHex == "#E8892A")
    }

    @Test func parentsNamedOnlyInTheMappingTakeColorsAfterTheFilesTypes() async throws {
        let store = try Store(location: .inMemory)
        // "Dev" is in neither the file nor the store; it is created as Coding's parent.
        let imp = makeImport([("Work", 0, 10), ("Work", 20, 10), ("Coding", 40, 10)])
        #expect(imp.types.map(\.name) == ["Work", "Coding"])
        _ = try await store.applyATimeLoggerImport(imp, parents: ["Coding": "Dev"], at: t(0))
        let types = try await store.allTypes()
        let colors = Dictionary(uniqueKeysWithValues: types.map { ($0.name, $0.colorHex) })
        #expect(colors == ["Work": "#2456C2", "Coding": "#E8892A", "Dev": "#0F8F84"])
        #expect(types.first { $0.name == "Coding" }?.parentID == types.first { $0.name == "Dev" }?.id)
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
                     comment: String = "", approximate: Bool = false, duration: Int? = nil) -> CSVEntryRow {
        CSVEntryRow(line: line, id: id, typeName: type, parentName: parent, start: t(start), end: end.map(t),
                    comment: comment, approximate: approximate, durationSeconds: duration)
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
            row(5, "Coding", 60, nil, approximate: true, duration: 30),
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
        // A row that was running when written arrives ended at start + duration: no timer starts.
        #expect(try await store.runningEntries().isEmpty)
        let wasRunning = try #require(try await store.allEntries().first { $0.start == t(60) })
        #expect(wasRunning.end == t(90) && wasRunning.approximate)

        let again = try await store.applyCSVImport(Array(rows.prefix(3)))
        #expect(again == CSVImportOutcome(newEntries: 0, updatedEntries: 0, unchangedEntries: 3, newTypeNames: []))
    }

    @Test func rowProblemsNameTheLineAndRollBackEverything() async throws {
        let store = try Store(location: .inMemory)
        let work = try await store.createType(name: "Work", parentID: nil, colorHex: nil)
        _ = try await store.createType(name: "Coding", parentID: work.id, colorHex: nil)

        await #expect(throws: StoreError.csvRow(line: 3, .wouldNestMoreThanOneLevel)) {
            try await store.applyCSVImport([row(2, "New", 0, 10), row(3, "Swift", parent: "coding", 0, 10)])
        }
        await #expect(throws: StoreError.csvRow(line: 6, .missingDuration)) {
            try await store.previewCSVImport([row(6, "Coding", 0, nil)])
        }
        await #expect(throws: StoreError.csvRow(line: 7, .endBeforeStart)) {
            try await store.applyCSVImport([row(6, "Coding", 0, 5), row(7, "Coding", 5, 4)])
        }
        await #expect(throws: StoreError.csvRow(line: 2, .wouldNestMoreThanOneLevel)) {
            try await store.applyCSVImport([row(2, "Loop", parent: "loop", 0, 10)])
        }
        #expect(try await store.allTypes().count == 2)
        #expect(try await store.allEntries().isEmpty)
    }

    // MARK: Rows that were running when the file was written

    private func export(_ store: Store, now: Int) async throws -> [CSVEntryRow] {
        let text = MyTimeCSV.encode(entries: try await store.allEntries(), types: try await store.allTypes(),
                                    timeZone: .gmt, now: t(now))
        return try MyTimeCSV.decode(Data(text.utf8))
    }

    /// Preview and apply must agree on counts and on errors.
    private func previewThenApply(_ store: Store, _ rows: [CSVEntryRow]) async throws -> CSVImportOutcome {
        let preview = try await store.previewCSVImport(rows)
        let applied = try await store.applyCSVImport(rows)
        #expect(preview == applied)
        return applied
    }

    @Test func aStaleExportDoesNotReopenAStoppedEntry() async throws {
        let store = try Store(location: .inMemory)
        let home = try await store.createType(name: "Home", parentID: nil, colorHex: nil)
        try await store.startTimer(typeID: home.id, at: t(0), exclusive: false)
        let rows = try await export(store, now: 100)
        try await store.stopTimer(typeID: home.id, at: t(3600))

        #expect(try await previewThenApply(store, rows) == CSVImportOutcome(unchangedEntries: 1))
        #expect(try await store.runningEntries().isEmpty)
        #expect(try await store.allEntries().map(\.end) == [t(3600)])
    }

    @Test func aRunningRowKeepsTheStoredEndAndStillUpdatesTheRest() async throws {
        let store = try Store(location: .inMemory)
        let home = try await store.createType(name: "Home", parentID: nil, colorHex: nil)
        try await store.startTimer(typeID: home.id, at: t(0), exclusive: false)
        var rows = try await export(store, now: 100)
        rows[0].comment = "edited"

        // Still running here: it keeps running.
        #expect(try await previewThenApply(store, rows) == CSVImportOutcome(updatedEntries: 1))
        #expect(try await store.runningEntries().map(\.comment) == ["edited"])

        // Stopped here since: it stays stopped where it was stopped.
        try await store.stopTimer(typeID: home.id, at: t(500))
        rows[0].comment = "again"
        #expect(try await previewThenApply(store, rows) == CSVImportOutcome(updatedEntries: 1))
        #expect(try await store.allEntries().map(\.end) == [t(500)])
        #expect(try await store.allEntries().map(\.comment) == ["again"])
    }

    @Test func aNewRunningRowArrivesEndedWhenTheFileWasWritten() async throws {
        let source = try Store(location: .inMemory)
        let work = try await source.createType(name: "Work", parentID: nil, colorHex: nil)
        let coding = try await source.createType(name: "Coding", parentID: work.id, colorHex: nil)
        try await source.startTimer(typeID: coding.id, at: t(1000), exclusive: false)
        let rows = try await export(source, now: 1600)
        #expect(rows.map(\.durationSeconds) == [600, 600])

        let store = try Store(location: .inMemory)
        #expect(try await previewThenApply(store, rows).newEntries == 2)
        #expect(try await store.runningEntries().isEmpty)
        #expect(try await store.allEntries().map(\.end) == [t(1600), t(1600)])
        try await expectTimerRules(store)
    }

    @Test func aRowThatEndsARunningEntryEndsItLikeUpdateEntry() async throws {
        let store = try Store(location: .inMemory)
        let work = try await store.createType(name: "Work", parentID: nil, colorHex: nil)
        let coding = try await store.createType(name: "Coding", parentID: work.id, colorHex: nil)
        let meetings = try await store.createType(name: "Meetings", parentID: work.id, colorHex: nil)
        try await store.startTimer(typeID: work.id, at: t(0), exclusive: false)
        try await store.startTimer(typeID: meetings.id, at: t(100), exclusive: false)
        try await store.startTimer(typeID: coding.id, at: t(300), exclusive: false)
        let workEntry = try #require(try await store.runningEntries().first { $0.typeID == work.id })

        let rows = [row(2, id: workEntry.id, "Work", 0, 200)]
        #expect(try await previewThenApply(store, rows) == CSVImportOutcome(updatedEntries: 1))
        try await expectTimerRules(store)
        let all = try await store.allEntries()
        #expect(all.count == 4)
        #expect(all.first { $0.id == workEntry.id }?.end == t(200))
        #expect(all.first { $0.typeID == meetings.id }?.end == t(200))
        let running = Dictionary(uniqueKeysWithValues: try await store.runningEntries().map { ($0.typeID, $0.start) })
        #expect(running == [work.id: t(300), coding.id: t(300)])
    }

    /// The rule is judged on the state after the last row: a row that ends the parent before its
    /// running child's start does not restart the parent when a later row ends the child.
    @Test(arguments: [false, true])
    func rowsEndingARunningParentAndChildLeaveNothingRunning(childFirst: Bool) async throws {
        let store = try Store(location: .inMemory)
        let work = try await store.createType(name: "Work", parentID: nil, colorHex: nil)
        let coding = try await store.createType(name: "Coding", parentID: work.id, colorHex: nil)
        try await store.startTimer(typeID: work.id, at: t(0), exclusive: false)
        try await store.startTimer(typeID: coding.id, at: t(300), exclusive: false)
        let running = try await store.runningEntries()
        let workEntry = try #require(running.first { $0.typeID == work.id })
        let codingEntry = try #require(running.first { $0.typeID == coding.id })

        var rows = [row(2, id: workEntry.id, "Work", 0, 200), row(3, id: codingEntry.id, "Coding", 300, 400)]
        if childFirst { rows.reverse() }
        #expect(try await previewThenApply(store, rows) == CSVImportOutcome(updatedEntries: 2))
        #expect(try await store.runningEntries().isEmpty)
        let all = try await store.allEntries()
        #expect(all.map(\.id) == [workEntry.id, codingEntry.id])
        #expect(all.map(\.end) == [t(200), t(400)])
        try await expectTimerRules(store)
    }

    /// A later export of the same timers: the parent was ended early by an edit (so it restarted at
    /// the child's start) and then everything stopped. Importing it adds that second parent
    /// session once and leaves nothing running.
    @Test func aLaterExportWithARestartedParentLeavesNothingRunning() async throws {
        let store = try Store(location: .inMemory)
        let work = try await store.createType(name: "Work", parentID: nil, colorHex: nil)
        let coding = try await store.createType(name: "Coding", parentID: work.id, colorHex: nil)
        try await store.startTimer(typeID: work.id, at: t(0), exclusive: false)
        try await store.startTimer(typeID: coding.id, at: t(300), exclusive: false)
        let running = try await store.runningEntries()
        let workEntry = try #require(running.first { $0.typeID == work.id })
        let codingEntry = try #require(running.first { $0.typeID == coding.id })
        let restartID = UUID()

        let rows = [row(2, id: workEntry.id, "Work", 0, 200), row(3, id: restartID, "Work", 300, 400),
                    row(4, id: codingEntry.id, "Coding", parent: "Work", 300, 400)]
        #expect(try await previewThenApply(store, rows) == CSVImportOutcome(newEntries: 1, updatedEntries: 2))
        #expect(try await store.runningEntries().isEmpty)
        #expect(Set(try await store.allEntries().map(\.id)) == [workEntry.id, restartID, codingEntry.id])
    }

    @Test func previewAndApplyReportTheSameRunningEntryError() async throws {
        let store = try Store(location: .inMemory)
        let home = try await store.createType(name: "Home", parentID: nil, colorHex: nil)
        let gym = try await store.createType(name: "Gym", parentID: nil, colorHex: nil)
        try await store.startTimer(typeID: home.id, at: t(0), exclusive: false)
        try await store.startTimer(typeID: gym.id, at: t(10), exclusive: false)
        let homeEntry = try #require(try await store.runningEntries().first { $0.typeID == home.id })
        // Moving the running Home entry onto Gym is refused before it could make Gym run twice.
        let rows = [row(2, "Home", 0, 5), row(3, id: homeEntry.id, "Gym", 0, nil)]
        let expected = StoreError.csvRow(line: 3, .cannotMoveRunningEntry(homeEntry.id))
        await #expect(throws: expected) { try await store.previewCSVImport(rows) }
        await #expect(throws: expected) { try await store.applyCSVImport(rows) }
        #expect(try await store.allEntries().count == 2)
    }

    /// An older export read after a rename names the running entry's old type. Moving the timer
    /// would start the renamed parent again for its still-running child, so the row is refused.
    @Test func aRowWithNoEndCannotMoveARunningEntryToAnotherType() async throws {
        let store = try Store(location: .inMemory)
        let work = try await store.createType(name: "Work", parentID: nil, colorHex: nil)
        let coding = try await store.createType(name: "Coding", parentID: work.id, colorHex: nil)
        try await store.startTimer(typeID: coding.id, at: t(0), exclusive: false)
        let rows = try await export(store, now: 100)
        try await store.renameType(id: work.id, to: "Job")
        let workEntry = try #require(try await store.runningEntries().first { $0.typeID == work.id })
        let line = try #require(rows.first { $0.id == workEntry.id }).line
        let typesBefore = try await store.allTypes()
        let entriesBefore = try await store.allEntries()

        let expected = StoreError.csvRow(line: line, .cannotMoveRunningEntry(workEntry.id))
        await #expect(throws: expected) { try await store.previewCSVImport(rows) }
        await #expect(throws: expected) { try await store.applyCSVImport(rows) }
        #expect(try await store.allEntries() == entriesBefore)
        #expect(Set(try await store.allTypes()) == Set(typesBefore))
    }

    @Test func aRunningRowOfTheSameTypeStillUpdatesStartCommentAndApproximate() async throws {
        let store = try Store(location: .inMemory)
        let home = try await store.createType(name: "Home", parentID: nil, colorHex: nil)
        try await store.startTimer(typeID: home.id, at: t(0), exclusive: false)
        let entry = try #require(try await store.runningEntries().first)
        let rows = [row(2, id: entry.id, "home", 30, nil, comment: "note", approximate: true, duration: 70)]
        #expect(try await previewThenApply(store, rows) == CSVImportOutcome(updatedEntries: 1))
        let updated = try #require(try await store.entry(id: entry.id))
        #expect(updated.typeID == home.id && updated.start == t(30) && updated.end == nil)
        #expect(updated.comment == "note" && updated.approximate)
    }

    @Test func aRowWithAnEndEndsAndMovesARunningEntryLikeAnEdit() async throws {
        let store = try Store(location: .inMemory)
        let home = try await store.createType(name: "Home", parentID: nil, colorHex: nil)
        let gym = try await store.createType(name: "Gym", parentID: nil, colorHex: nil)
        try await store.startTimer(typeID: home.id, at: t(0), exclusive: false)
        let entry = try #require(try await store.runningEntries().first)
        let rows = [row(2, id: entry.id, "Gym", 0, 50)]
        #expect(try await previewThenApply(store, rows) == CSVImportOutcome(updatedEntries: 1))
        #expect(try await store.runningEntries().isEmpty)
        let moved = try #require(try await store.entry(id: entry.id))
        #expect(moved.typeID == gym.id && moved.end == t(50))
    }

    @Test func exportingAndImportingBackChangesNothingAndRebuildsTypesElsewhere() async throws {
        let store = try Store(location: .inMemory)
        let work = try await store.createType(name: "Work", parentID: nil, colorHex: nil)
        let coding = try await store.createType(name: "Coding", parentID: work.id, colorHex: nil)
        _ = try await store.createEntry(typeID: coding.id, start: t(0), end: t(100), comment: "a,\"b\"\r\nc")
        try await store.startTimer(typeID: coding.id, at: t(200), exclusive: false)
        let text = MyTimeCSV.encode(entries: try await store.allEntries(), types: try await store.allTypes(),
                                    timeZone: TimeZone(identifier: "America/New_York")!, now: t(300))
        let rows = try MyTimeCSV.decode(Data(text.utf8))
        #expect(try await previewThenApply(store, rows) == CSVImportOutcome(unchangedEntries: 3))
        try await expectTimerRules(store)

        let fresh = try Store(location: .inMemory)
        #expect(try await previewThenApply(fresh, rows).newEntries == 3)
        let types = try await fresh.allTypes()
        #expect(types.first { $0.name == "Coding" }?.parentID == types.first { $0.name == "Work" }?.id)
        try await expectTimerRules(fresh)
    }

    @Test func tenThousandRowsImportQuickly() async throws {
        let store = try Store(location: .inMemory)
        let work = try await store.createType(name: "Work", parentID: nil, colorHex: nil)
        try await store.startTimer(typeID: work.id, at: t(0), exclusive: false)
        let rows = (0..<10_000).map { row($0 + 2, "Type \($0 % 40)", parent: $0 % 2 == 0 ? nil : "Work", $0 * 10, $0 * 10 + 5) }
        let clock = ContinuousClock()
        let start = clock.now
        #expect(try await store.applyCSVImport(rows).newEntries == 10_000)
        #expect(clock.now - start < .seconds(5))
    }
}
