import Foundation
import Testing
@testable import MyTimeCore

/// Leaving types out of a parsed aTimeLogger export. All input here is made up.
@Suite struct ATimeLoggerSelectionTests {
    typealias Row = ATimeLoggerFixture.Row
    let utc = ATimeLoggerFixture.calendar("UTC")
    let newYork = ATimeLoggerFixture.calendar("America/New_York")

    func at(_ iso: String) -> Date { Timestamp.parse(iso)! }

    /// Three types over three days, newest first, with one entry that crosses midnight.
    func sample(calendar: Calendar) throws -> ATimeLoggerImport {
        try ATimeLoggerImporter.parse(ATimeLoggerFixture.export([
            Row(type: "Chores", seconds: 1800, from: "2024-03-05", to: "2024-03-05"),
            Row(type: "Work", seconds: 4 * 3600, from: "2024-03-04", to: "2024-03-04"),
            Row(type: "Coding @ Work", seconds: 2 * 3600, from: "2024-03-04", to: "2024-03-04"),
            Row(type: "Sleep", seconds: 8 * 3600, from: "2024-03-03", to: "2024-03-04"),
            Row(type: "Work", seconds: 3 * 3600, from: "2024-03-03", to: "2024-03-03"),
            Row(type: "Chores", seconds: 900, from: "2024-03-01", to: "2024-03-01", comment: "bins"),
        ]), fileName: "export.csv", calendar: calendar)
    }

    @Test func leavesOutTheTypeAndItsEntriesAndNothingElse() throws {
        let imp = try sample(calendar: utc)
        let kept = imp.excluding(typeNames: ["Chores"], calendar: utc)

        #expect(kept.types.map(\.name) == imp.types.map(\.name).filter { $0 != "Chores" })
        #expect(kept.types == imp.types.filter { $0.name != "Chores" })
        #expect(kept.entries == imp.entries.filter { $0.typeName != "Chores" })
        #expect(kept.entries.count == 4)
        // The file is the same file: a second import of it is still recognized.
        #expect(kept.fileSHA256 == imp.fileSHA256)
        #expect(kept.fileName == imp.fileName)
        #expect(kept.lineCount == imp.lineCount)
    }

    @Test func theRemainingEntriesKeepTheirClockTimes() throws {
        let imp = try sample(calendar: utc)
        for name in imp.types.map(\.name) {
            let kept = imp.excluding(typeNames: [name], calendar: utc)
            for type in kept.types {
                #expect(kept.entries(of: type.name) == imp.entries(of: type.name), "\(type.name) without \(name)")
            }
        }
    }

    @Test func namesMatchIgnoringCaseAndSurroundingSpaces() throws {
        let imp = try sample(calendar: utc)
        let kept = imp.excluding(typeNames: ["  coding @ WORK "], calendar: utc)
        #expect(!kept.types.contains { $0.name == "Coding @ Work" })
        #expect(kept.entries.count == imp.entries.count - 1)
        // Leaving a child out does not touch its parent, and the other way round.
        #expect(kept.entries(of: "Work").count == 2)
        let withoutWork = imp.excluding(typeNames: ["Work"], calendar: utc)
        #expect(withoutWork.entries(of: "Coding @ Work").count == 1)
        #expect(withoutWork.types.first { $0.name == "Coding @ Work" }?.suggestedParentName == "Work")
    }

    @Test func namesThatMatchNothingChangeNothing() throws {
        let imp = try sample(calendar: utc)
        #expect(imp.excluding(typeNames: [], calendar: utc) == imp)
        #expect(imp.excluding(typeNames: ["Reading", ""], calendar: utc) == imp)
    }

    @Test func firstAndLastDayFollowTheRemainingEntries() throws {
        for calendar in [utc, newYork] {
            let imp = try sample(calendar: calendar)
            func day(_ text: String) -> Date {
                calendar.date(from: DateComponents(year: 2024, month: 3, day: Int(text)!))!
            }
            #expect(imp.firstDay == day("1"))
            #expect(imp.lastDay == day("5"))

            let withoutChores = imp.excluding(typeNames: ["Chores"], calendar: calendar)
            #expect(withoutChores.firstDay == day("3"))
            #expect(withoutChores.lastDay == day("4"))

            // Sleep ends on the 4th, the day after it starts.
            let sleepOnly = imp.excluding(typeNames: ["Chores", "Work", "Coding @ Work"], calendar: calendar)
            #expect(sleepOnly.entries.count == 1)
            #expect(sleepOnly.firstDay == day("3"))
            #expect(sleepOnly.lastDay == day("4"))
        }
    }

    /// The days are worked out from where entries were placed, not from the file's own dates, so
    /// the two must agree for a file that was placed on its dates.
    @Test func daysFromPlacementsAgreeWithTheParsersDays() throws {
        for calendar in [utc, newYork] {
            let imp = try sample(calendar: calendar)
            #expect(imp.dateMismatchCount == 0)
            #expect(imp.entries.map(\.start).min().map { calendar.startOfDay(for: $0) } == imp.firstDay)
            #expect(imp.entries.map(\.end).max().map { calendar.startOfDay(for: $0) } == imp.lastDay)
        }
    }

    @Test func leavingEverythingOutLeavesNoEntriesAndNoDays() throws {
        let imp = try sample(calendar: utc)
        let nothing = imp.excluding(typeNames: Set(imp.types.map(\.name)), calendar: utc)
        #expect(nothing.entries.isEmpty)
        #expect(nothing.types.isEmpty)
        #expect(nothing.firstDay == nil)
        #expect(nothing.lastDay == nil)
    }

    // MARK: In the store

    @Test func importingASelectionCreatesOnlyItsTypesAndEntries() async throws {
        let store = try Store(location: .inMemory)
        let imp = try sample(calendar: utc)
        let selection = imp.excluding(typeNames: ["Chores"], calendar: utc)
        let batch = try await store.applyATimeLoggerImport(selection, parents: ["Coding @ Work": "Work"], at: t(0))

        #expect(batch.entryCount == 4)
        let types = try await store.allTypes()
        #expect(Set(types.map(\.name)) == ["Work", "Coding @ Work", "Sleep"])
        let entries = try await store.allEntries()
        #expect(entries.count == 4)
        #expect(Set(entries.map(\.start)) == Set(selection.entries.map(\.start)))

        // It is the same file, so the rest of it cannot be added by importing it again...
        await #expect(throws: StoreError.fileAlreadyImported(batch)) {
            try await store.applyATimeLoggerImport(imp, parents: [:], at: t(10))
        }
        // ...until the first import is undone, which removes all of it.
        try await store.undoImport(batchID: batch.id)
        #expect(try await store.allTypes().isEmpty)
        #expect(try await store.allEntries().isEmpty)
        let whole = try await store.applyATimeLoggerImport(imp, parents: [:], at: t(20))
        #expect(whole.entryCount == 6)
    }

    @Test func anImportWithNoEntriesIsRefusedAndNotRecorded() async throws {
        let store = try Store(location: .inMemory)
        let imp = try sample(calendar: utc)
        let nothing = imp.excluding(typeNames: Set(imp.types.map(\.name)), calendar: utc)
        await #expect(throws: StoreError.importHasNoEntries) {
            try await store.applyATimeLoggerImport(nothing, parents: [:], at: t(0))
        }
        #expect(try await store.importBatches().isEmpty)
        #expect(try await store.allTypes().isEmpty)
        // The file was not marked as imported, so it can still be imported.
        _ = try await store.applyATimeLoggerImport(imp, parents: [:], at: t(10))
        #expect(try await store.allEntries().count == 6)
    }
}
