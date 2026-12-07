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

    /// Why the type is left out after the entries are laid out rather than before: the layout
    /// reads the order of all types within a day, so the same file without a type's rows would
    /// put the others at different times.
    @Test func leavingATypeOutIsNotTheSameAsAFileWithoutIt() throws {
        // One day, newest first: two stretches of A with B and then C starting after them.
        let rows = [
            Row(type: "C", seconds: 3600, from: "2024-03-04", to: "2024-03-04"),
            Row(type: "A", seconds: 2 * 3600, from: "2024-03-04", to: "2024-03-04"),
            Row(type: "B", seconds: 3600, from: "2024-03-04", to: "2024-03-04"),
            Row(type: "A", seconds: 3 * 3600, from: "2024-03-04", to: "2024-03-04"),
        ]
        func parse(_ rows: [Row]) throws -> ATimeLoggerImport {
            try ATimeLoggerImporter.parse(ATimeLoggerFixture.export(rows), fileName: "export.csv", calendar: utc)
        }
        let whole = try parse(rows)
        let withoutA = whole.excluding(typeNames: ["A"], calendar: utc)
        let fileWithoutA = try parse(rows.filter { $0.type != "A" })

        let c = try #require(whole.entries(of: "C").first)
        // C starts no earlier than the second stretch of A, which follows the first.
        #expect(c.start >= at("2024-03-04T12:00:00Z"))
        #expect(withoutA.entries(of: "C") == [c])
        #expect(withoutA.entries(of: "B") == whole.entries(of: "B"))
        // In a file that never had A, nothing holds C back.
        #expect(fileWithoutA.entries(of: "C").first?.start != c.start)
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

    /// An entry too long for its day is placed running into the next one. The days then come
    /// from where the entries were placed, whatever is left out, so leaving out a type that has
    /// nothing to do with the last day does not change it.
    @Test func theDaysDoNotDependOnWhetherAnUnrelatedTypeIsLeftOut() throws {
        let imp = try ATimeLoggerImporter.parse(ATimeLoggerFixture.export([
            Row(type: "A", seconds: 13 * 3600, from: "2024-03-05", to: "2024-03-05"),
            Row(type: "A", seconds: 13 * 3600, from: "2024-03-05", to: "2024-03-05"),
            Row(type: "C", seconds: 3600, from: "2024-03-04", to: "2024-03-04"),
            Row(type: "B", seconds: 3600, from: "2024-03-03", to: "2024-03-03"),
        ]), fileName: "export.csv", calendar: utc)
        // Two 13-hour entries of one type cannot both fit on the 5th.
        #expect(imp.dateMismatchCount == 1)
        #expect(imp.lastDay == at("2024-03-05T00:00:00Z"))
        let lastEnd = try #require(imp.entries.map(\.end).max())
        #expect(lastEnd > at("2024-03-06T00:00:00Z"))

        let everything = imp.excluding(typeNames: [], calendar: utc)
        let withoutC = imp.excluding(typeNames: ["C"], calendar: utc)
        #expect(everything.entries == imp.entries)
        #expect(everything.firstDay == at("2024-03-03T00:00:00Z"))
        #expect(everything.lastDay == at("2024-03-06T00:00:00Z"))
        #expect(withoutC.firstDay == everything.firstDay)
        #expect(withoutC.lastDay == everything.lastDay)
        // Leaving out the type that holds the last day does move it.
        #expect(imp.excluding(typeNames: ["A"], calendar: utc).lastDay == at("2024-03-04T00:00:00Z"))
    }

    /// The days are read in the calendar given here, not the one the file was parsed in, so they
    /// agree with each other if the Mac's time zone changes while the preview is open.
    @Test func theDaysAreReadInTheGivenCalendarWhateverIsLeftOut() throws {
        let losAngeles = ATimeLoggerFixture.calendar("America/Los_Angeles")
        let tokyo = ATimeLoggerFixture.calendar("Asia/Tokyo")
        let imp = try ATimeLoggerImporter.parse(ATimeLoggerFixture.export([
            Row(type: "A", seconds: 3600, from: "2024-03-05", to: "2024-03-05"),
            Row(type: "B", seconds: 3600, from: "2024-03-04", to: "2024-03-04"),
        ]), fileName: "export.csv", calendar: losAngeles)
        let everything = imp.excluding(typeNames: [], calendar: tokyo)
        let withoutB = imp.excluding(typeNames: ["B"], calendar: tokyo)
        #expect(everything.lastDay == withoutB.lastDay)
        #expect(everything.lastDay == tokyo.startOfDay(for: try #require(imp.entries.last).end))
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
