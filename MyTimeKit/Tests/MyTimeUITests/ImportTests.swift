import Foundation
import MyTimeCore
import Testing
@testable import MyTimeUI

/// Synthetic aTimeLogger export, newest first. Nothing here comes from a real export.
private let export = """
    Activity type,Duration,From,To,Comment,Tags
    Work,08:00:00,2024-02-14,2024-02-14,,
    Code review @ Work,01:30:00,2024-02-14,2024-02-14,,
    Reading,00:45:00,2024-02-13,2024-02-13,,
    Sport,01:30:00,2024-01-20,2024-01-20,,
    Running @ Sport,00:50:00,2024-01-20,2024-01-20,,
    Gym @ Errands,00:30:00,2024-01-19,2024-01-19,,
    Work,08:15:00,2023-11-03,2023-11-03,,

    """

@Suite struct ImportTests {
    let calendar = gregorian()
    let scratch: ScratchFolder
    let store: Store

    init() throws {
        scratch = try ScratchFolder()
        store = try Store(location: .inMemory)
    }

    private func write(_ text: String, _ name: String) throws -> URL {
        let url = scratch.url.appendingPathComponent(name)
        try Data(text.utf8).write(to: url)
        return url
    }

    private func parsed() throws -> ATimeLoggerImport {
        try ATimeLoggerImporter.parse(Data(export.utf8), fileName: "export.csv", calendar: calendar)
    }

    @Test func previewMarksExistingNestableAndTopLevelTypes() async throws {
        let work = try await store.createType(name: "work", parentID: nil, colorHex: "#2456C2")
        _ = try await store.createType(name: "Errands", parentID: work.id, colorHex: nil)
        let preview = ATimeLoggerPreview(try parsed(), existingTypes: try await store.allTypes(), calendar: calendar)

        let placements = Dictionary(uniqueKeysWithValues: preview.rows.map { ($0.name, $0.placement) })
        #expect(placements["Work"] == .existing)
        #expect(placements["Code review @ Work"] == .nestable(parent: "Work"))
        #expect(placements["Running @ Sport"] == .nestable(parent: "Sport"))
        #expect(placements["Sport"] == .topLevel)
        #expect(placements["Reading"] == .topLevel)
        // "Errands" exists but is itself a child, so nothing can go under it.
        #expect(placements["Gym @ Errands"] == .topLevel)

        #expect(preview.entryCount == 7)
        #expect(preview.typesToCreate == 5)
        #expect(preview.defaultNesting == ["Code review @ Work", "Running @ Sport"])
        #expect(preview.parents(nesting: preview.defaultNesting)
                == ["Code review @ Work": "Work", "Running @ Sport": "Sport"])
        #expect(preview.parents(nesting: ["Running @ Sport"]) == ["Running @ Sport": "Sport"])
        #expect(preview.yearSpan(calendar: calendar) == "2023 to 2024")
        #expect(preview.dateRange(calendar: calendar, locale: Locale(identifier: "en_US"))
                == "Nov 3, 2023 to Feb 14, 2024")
    }

    @Test func predictedColorsMatchWhatTheStoreAssigns() async throws {
        _ = try await store.createType(name: "Work", parentID: nil, colorHex: "#2456C2")
        let file = try parsed()
        let preview = ATimeLoggerPreview(file, existingTypes: try await store.allTypes(), calendar: calendar)
        let nesting = preview.defaultNesting
        let predicted = preview.colors(nesting: nesting)

        _ = try await store.applyATimeLoggerImport(file, parents: preview.parents(nesting: nesting), at: Date())
        let types = try await store.allTypes()
        for type in types {
            #expect(predicted[type.name] == type.colorHex, "\(type.name)")
        }
        let byName = Dictionary(uniqueKeysWithValues: types.map { ($0.name, $0) })
        #expect(byName["Code review @ Work"]?.parentID == byName["Work"]?.id)
        #expect(byName["Running @ Sport"]?.parentID == byName["Sport"]?.id)
    }

    // MARK: Unchecked types

    @Test func everyTypeStartsChecked() async throws {
        let preview = ATimeLoggerPreview(try parsed(), existingTypes: [], calendar: calendar)
        #expect(preview.rows.count == 6)
        #expect(preview.rows.allSatisfy { $0.isIncluded })
        #expect(preview.selection == preview.file)
    }

    @Test func anUncheckedTypeStaysListedButIsLeftOutOfTheNumbers() async throws {
        let file = try parsed()
        let all = ATimeLoggerPreview(file, existingTypes: [], calendar: calendar)
        let preview = ATimeLoggerPreview(file, existingTypes: [], excluded: ["Work"], calendar: calendar)

        // The list is the same list, in the same order, so a row can be checked again.
        let names = preview.rows.map { $0.name }
        let allNames = all.rows.map { $0.name }
        #expect(names == allNames)
        #expect(preview.rows.filter { !$0.isIncluded }.map(\.name) == ["Work"])
        #expect(preview.rows.first { $0.name == "Work" }?.entryCount == 2)

        #expect(preview.entryCount == 5)
        #expect(preview.typesToCreate == 5)
        #expect(preview.selection.entries.allSatisfy { $0.typeName != "Work" })
        // Without Work the oldest entry is the one from January 19.
        #expect(preview.yearSpan(calendar: calendar) == "2024")
        #expect(preview.dateRange(calendar: calendar, locale: Locale(identifier: "en_US"))
                == "Jan 19, 2024 to Feb 14, 2024")
        #expect(preview.colors(nesting: [])["Work"] == nil)
    }

    @Test func aTypeCannotNestUnderANewParentThatIsLeftOut() async throws {
        let file = try parsed()
        let nesting = ATimeLoggerPreview(file, existingTypes: [], calendar: calendar).defaultNesting
        #expect(nesting == ["Code review @ Work", "Running @ Sport"])

        let preview = ATimeLoggerPreview(file, existingTypes: [], excluded: ["Sport"], calendar: calendar)
        let placements = Dictionary(uniqueKeysWithValues: preview.rows.map { ($0.name, $0.placement) })
        #expect(placements["Running @ Sport"] == .topLevel)
        #expect(placements["Code review @ Work"] == .nestable(parent: "Work"))
        // The box that was checked for it no longer counts, and no Sport type is asked for.
        #expect(preview.parents(nesting: nesting) == ["Code review @ Work": "Work"])

        _ = try await store.applyATimeLoggerImport(preview.selection, parents: preview.parents(nesting: nesting), at: Date())
        let types = try await store.allTypes()
        #expect(Set(types.map(\.name)) == ["Work", "Code review @ Work", "Reading", "Running @ Sport", "Gym @ Errands"])
        #expect(types.first { $0.name == "Running @ Sport" }?.parentID == nil)
    }

    @Test func aTypeCanStillNestUnderAnExistingParentWhoseEntriesAreLeftOut() async throws {
        let work = try await store.createType(name: "Work", parentID: nil, colorHex: "#2456C2")
        let file = try parsed()
        let preview = ATimeLoggerPreview(file, existingTypes: try await store.allTypes(), excluded: ["Work"],
                                         calendar: calendar)
        let rows = Dictionary(uniqueKeysWithValues: preview.rows.map { ($0.name, $0) })
        #expect(rows["Work"]?.isIncluded == false)
        #expect(rows["Code review @ Work"]?.placement == .nestable(parent: "Work"))

        let nesting = preview.defaultNesting
        _ = try await store.applyATimeLoggerImport(preview.selection, parents: preview.parents(nesting: nesting), at: Date())
        let types = try await store.allTypes()
        #expect(types.first { $0.name == "Code review @ Work" }?.parentID == work.id)
        #expect(try await store.allEntries().filter { $0.typeID == work.id }.isEmpty)
    }

    @Test func aLeftOutChildIsNotAskedToNest() async throws {
        let file = try parsed()
        let nesting = ATimeLoggerPreview(file, existingTypes: [], calendar: calendar).defaultNesting
        let preview = ATimeLoggerPreview(file, existingTypes: [], excluded: ["Running @ Sport"], calendar: calendar)
        #expect(preview.parents(nesting: nesting) == ["Code review @ Work": "Work"])
    }

    @Test func predictedColorsMatchWhatTheStoreAssignsWithATypeLeftOut() async throws {
        _ = try await store.createType(name: "Work", parentID: nil, colorHex: "#2456C2")
        let file = try parsed()
        // Types are listed longest first, so Reading comes before Gym @ Errands: leaving it out moves
        // that one's color up.
        let preview = ATimeLoggerPreview(file, existingTypes: try await store.allTypes(), excluded: ["reading"],
                                         calendar: calendar)
        let nesting = preview.defaultNesting
        let predicted = preview.colors(nesting: nesting)
        #expect(predicted["Reading"] == nil)
        let whole = ATimeLoggerPreview(file, existingTypes: try await store.allTypes(), calendar: calendar)
        let wholeColors = whole.colors(nesting: nesting)
        #expect(predicted["Gym @ Errands"] == wholeColors["Reading"])
        #expect(predicted["Sport"] == wholeColors["Sport"])

        let batch = try await store.applyATimeLoggerImport(preview.selection, parents: preview.parents(nesting: nesting),
                                                           at: Date())
        #expect(batch.entryCount == preview.entryCount)
        let types = try await store.allTypes()
        #expect(!types.contains { $0.name == "Reading" })
        #expect(types.count == 5)
        for type in types {
            #expect(predicted[type.name] == type.colorHex, "\(type.name)")
        }
    }

    @Test func withEverythingUncheckedThereIsNothingToImport() async throws {
        let file = try parsed()
        let preview = ATimeLoggerPreview(file, existingTypes: [], excluded: Set(file.types.map(\.name)),
                                         calendar: calendar)
        #expect(preview.rows.count == 6)
        #expect(preview.rows.allSatisfy { !$0.isIncluded })
        #expect(preview.entryCount == 0)
        #expect(preview.typesToCreate == 0)
        #expect(preview.yearSpan(calendar: calendar) == "—")
        #expect(preview.dateRange(calendar: calendar) == "")
        #expect(preview.parents(nesting: preview.defaultNesting).isEmpty)
    }

    @Test func loadsAnATimeLoggerExport() async throws {
        let url = try write(export, "export.csv")
        guard case .aTimeLogger(let file, let batch) = await ImportContent.load(url, store: store, calendar: calendar) else {
            Issue.record("expected an aTimeLogger preview")
            return
        }
        #expect(batch == nil)
        #expect(file.fileName == "export.csv")
        #expect(file.entries.count == 7)
    }

    /// The export that gives start and finish times goes through the same preview, checkboxes
    /// and all, and its entries are imported at those times.
    @Test func loadsAnExportWithClockTimes() async throws {
        let timed = "type,start,finish,comment,tags\r\n"
            + "Work,2024-02-14T14:05,2024-02-14T18:20:41,,\r\n"
            + "Code review @ Work,2024-02-14T09:30:00,2024-02-14T10:15:00,,\r\n"
            + "Work,2024-02-14T09:00:05,2024-02-14T12:00:00,,\r\n"
            + "Errands,2024-02-13T08:00:00,2024-02-13T08:12:00,,\r\n"
        let url = try write(timed, "report.csv")
        guard case .aTimeLogger(let file, let batch) = await ImportContent.load(url, store: store, calendar: calendar) else {
            Issue.record("expected an aTimeLogger preview")
            return
        }
        #expect(batch == nil)
        #expect(file.hasClockTimes)
        #expect(file.lineCount == 5)

        let preview = ATimeLoggerPreview(file, existingTypes: [], excluded: ["Errands"], calendar: calendar)
        #expect(preview.rows.map(\.name) == ["Work", "Code review @ Work", "Errands"])
        #expect(preview.rows.map(\.isIncluded) == [true, true, false])
        #expect(preview.rows[1].placement == .nestable(parent: "Work"))
        #expect(preview.entryCount == 3)
        #expect(preview.typesToCreate == 2)
        #expect(preview.dateRange(calendar: calendar, locale: Locale(identifier: "en_US")) == "Feb 14, 2024")

        _ = try await store.applyATimeLoggerImport(preview.selection, parents: preview.parents(nesting: preview.defaultNesting),
                                                   at: Date())
        let entries = try await store.allEntries().sorted { $0.start < $1.start }
        let wallTimes = Date.FormatStyle(locale: Locale(identifier: "en_GB"), calendar: calendar, timeZone: calendar.timeZone)
            .hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).second(.twoDigits)
        #expect(entries.map { $0.start.formatted(wallTimes) } == ["09:00:05", "09:30:00", "14:05:00"])
        #expect(entries.compactMap { $0.end?.formatted(wallTimes) } == ["12:00:00", "10:15:00", "18:20:41"])
        #expect(entries.allSatisfy { !$0.approximate })
        #expect(try await store.allTypes().map(\.name).sorted() == ["Code review @ Work", "Work"])
    }

    @Test func knowsWhenAnExportWasImportedBefore() async throws {
        let url = try write(export, "export.csv")
        let imported = try await store.applyATimeLoggerImport(try parsed(), parents: [:], at: Date())
        guard case .aTimeLogger(_, let batch) = await ImportContent.load(url, store: store, calendar: calendar) else {
            Issue.record("expected an aTimeLogger preview")
            return
        }
        #expect(batch?.id == imported.id)
    }

    @Test func listsProblemsInAnExport() async throws {
        let url = try write("Activity type,Duration,From,To,Comment,Tags\nWork,eight hours,2024-02-14,2024-02-14,,\n",
                            "broken.csv")
        guard case .problems(let kind, let lines, _) = await ImportContent.load(url, store: store, calendar: calendar) else {
            Issue.record("expected problems")
            return
        }
        #expect(kind == .aTimeLogger)
        #expect(lines == ["Line 2: invalid duration \"eight hours\""])
    }

    @Test func previewsAMyTimeCSV() async throws {
        let work = try await store.createType(name: "Work", parentID: nil, colorHex: nil)
        let kept = try await store.createEntry(typeID: work.id, start: Date(timeIntervalSince1970: 1_700_000_000),
                                               end: Date(timeIntervalSince1970: 1_700_003_600), comment: "")
        var edited = try await store.createEntry(typeID: work.id, start: Date(timeIntervalSince1970: 1_700_010_000),
                                                 end: Date(timeIntervalSince1970: 1_700_013_600), comment: "")
        edited.comment = "changed"
        let reading = ActivityType(name: "Reading", colorHex: "#5E6B1F")
        let added = Entry(typeID: reading.id, start: Date(timeIntervalSince1970: 1_700_020_000),
                          end: Date(timeIntervalSince1970: 1_700_021_000))
        let csv = MyTimeCSV.encode(entries: [kept, edited, added], types: [work, reading], timeZone: calendar.timeZone,
                                   now: Date())
        let url = try write(csv, "mytime.csv")

        guard case .myTime(let rows, let outcome, let lineCount) = await ImportContent.load(url, store: store, calendar: calendar)
        else {
            Issue.record("expected a MyTime preview")
            return
        }
        #expect(rows.count == 3)
        #expect(lineCount == 4)
        #expect(outcome == CSVImportOutcome(newEntries: 1, updatedEntries: 1, unchangedEntries: 1, newTypeNames: ["Reading"]))
        // A preview changes nothing.
        #expect(try await store.allTypes().count == 1)
    }

    @Test func listsDecodeProblemsWithTheirLines() async throws {
        let csv = """
            id,type,parent,start,end,duration,comment,approximate
            nope,Work,,2026-12-01T09:00:00+01:00,2026-12-01T12:00:00+01:00,3:00:00,,false
            ,,,2026-12-03T09:00:00+01:00,,1:00:00,,false

            """
        let url = try write(csv, "mytime.csv")
        guard case .problems(let kind, let lines, _) = await ImportContent.load(url, store: store, calendar: calendar) else {
            Issue.record("expected problems")
            return
        }
        #expect(kind == .myTime)
        #expect(lines == ["Line 2: invalid id \"nope\"", "Line 3: empty type"])
    }

    @Test func rowProblemsFromTheStoreReadAsSentencesNotCaseNames() {
        let moved = ImportContent.problemLines(StoreError.csvRow(line: 3, .cannotMoveRunningEntry(UUID())))
        #expect(moved == ["Line 3: this entry’s timer is still running under another type; stop the timer, then import again"])
        let missing = ImportContent.problemLines(StoreError.csvRow(line: 4, .missingDuration))
        #expect(missing == ["Line 4: a row for a running entry needs a duration"])
        // Cases without wording of their own fall back to the alert's sentence.
        let other = ImportContent.problemLines(StoreError.csvRow(line: 5, .typeNotFound(UUID())))
        #expect(other == ["Line 5: That type no longer exists."])
    }

    @Test func storeRefusalsReadAsLineProblems() {
        let lines = ImportContent.problemLines(StoreError.csvRow(line: 12, .endBeforeStart))
        #expect(lines == ["Line 12: end is before start"])
    }

    @Test func otherFilesAreNotImportable() async throws {
        let url = try write("Date,Description,Amount\n2026-12-01,Coffee,-3.50\n", "bank.csv")
        guard case .unknown(let lineCount) = await ImportContent.load(url, store: store, calendar: calendar) else {
            Issue.record("expected unknown")
            return
        }
        #expect(lineCount == 2)

        let missing = scratch.url.appendingPathComponent("missing.csv")
        guard case .unreadable = await ImportContent.load(missing, store: store, calendar: calendar) else {
            Issue.record("expected unreadable")
            return
        }
    }

    @Test func countsLines() {
        #expect(ImportContent.physicalLineCount(Data()) == 0)
        #expect(ImportContent.physicalLineCount(Data("a".utf8)) == 1)
        #expect(ImportContent.physicalLineCount(Data("a\nb\n".utf8)) == 2)
        #expect(ImportContent.physicalLineCount(Data("a\nb".utf8)) == 2)
    }
}
