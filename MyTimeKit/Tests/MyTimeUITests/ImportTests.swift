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
        let preview = ATimeLoggerPreview(try parsed(), existingTypes: try await store.allTypes())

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
        let preview = ATimeLoggerPreview(file, existingTypes: try await store.allTypes())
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
