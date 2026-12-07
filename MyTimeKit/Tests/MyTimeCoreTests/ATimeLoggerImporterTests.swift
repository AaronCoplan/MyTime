import CryptoKit
import Foundation
import Testing
@testable import MyTimeCore

@Suite struct ATimeLoggerImporterTests {
    typealias Row = ATimeLoggerFixture.Row
    let utc = ATimeLoggerFixture.calendar("UTC")
    let newYork = ATimeLoggerFixture.calendar("America/New_York")

    func at(_ iso: String) -> Date { Timestamp.parse(iso)! }

    func parse(_ rows: [Row], calendar: Calendar? = nil, anchorHour: Int = 9) throws -> ATimeLoggerImport {
        try ATimeLoggerImporter.parse(ATimeLoggerFixture.export(rows), fileName: "export.csv",
                                      calendar: calendar ?? utc, anchorHour: anchorHour)
    }

    // MARK: Reading the file

    @Test func readsEntriesAndSkipsSummaryBlock() throws {
        let data = ATimeLoggerFixture.export([
            Row(type: "Reading", seconds: 1800, from: "2024-03-02", to: "2024-03-02", comment: "chapter 3, \"the end\""),
            Row(type: "Work", seconds: 3 * 3600, from: "2024-03-01", to: "2024-03-01"),
        ])
        let imp = try ATimeLoggerImporter.parse(data, fileName: "export.csv", calendar: utc)
        #expect(imp.fileName == "export.csv")
        #expect(imp.fileSHA256 == SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined())
        #expect(imp.fileSHA256.count == 64)
        #expect(imp.lineCount == 7)
        #expect(imp.entries.map(\.typeName) == ["Work", "Reading"])
        #expect(imp.entries.map(\.comment) == ["", "chapter 3, \"the end\""])
        #expect(imp.entries[0].start == at("2024-03-01T09:00:00Z"))
        #expect(imp.entries[0].end == at("2024-03-01T12:00:00Z"))
        #expect(imp.entries[1].start == at("2024-03-02T09:00:00Z"))
        #expect(imp.firstDay == at("2024-03-01T00:00:00Z"))
        #expect(imp.lastDay == at("2024-03-02T00:00:00Z"))
        #expect(imp.crossMidnightCount == 0)
        #expect(imp.dateMismatchCount == 0)
    }

    @Test func toleratesCRLFNoBOMAndMissingTrailingColumns() throws {
        let text = "Activity type,Duration,From,To\r\nWork,01:00:00,2024-01-01,2024-01-01\r\n"
            + "Gym,00:30:00,2024-01-01,2024-01-01,just a comment\r\n"
        let imp = try ATimeLoggerImporter.parse(Data(text.utf8), fileName: "x.csv", calendar: utc)
        #expect(imp.entries.count == 2)
        #expect(imp.lineCount == 3)
        #expect(imp.entries.map(\.comment).sorted() == ["", "just a comment"])
    }

    @Test func stopsAtSummaryHeaderEvenWithoutSeparator() throws {
        let text = "Activity type,Duration,From,To,Comment,Tags\nWork,100:00:00,2024-01-01,2024-01-05,,\n"
            + "Activity type,Duration,Percent\nWork,100:00:00,100%\nTotal,100:00"
        let imp = try ATimeLoggerImporter.parse(Data(text.utf8), fileName: "x.csv", calendar: utc)
        #expect(imp.entries.count == 1)
        #expect(imp.entries[0].end.timeIntervalSince(imp.entries[0].start) == 360_000)
        #expect(imp.lineCount == 5)
    }

    @Test func blankLinesAnywhereAreSkipped() throws {
        let text = "\nActivity type,Duration,From,To,Comment,Tags\n\nWork,01:00:00,2024-01-03,2024-01-03,,\n\n\n"
            + "Work,01:00:00,2024-01-02,2024-01-02,,\r\n\r\nWork,01:00:00,2024-01-01,2024-01-01,,\n\n,\n\n"
            + "Activity type,Duration,Percent\nWork,03:00:00,100.00%\n\nTotal,03:00\n\n"
        let imp = try ATimeLoggerImporter.parse(Data(text.utf8), fileName: "x.csv", calendar: utc)
        #expect(imp.entries.count == 3)
    }

    @Test func anEntryAfterTheSeparatorIsAnErrorNotDropped() {
        let text = """
            Activity type,Duration,From,To,Comment,Tags
            Work,01:00:00,2024-01-03,2024-01-03,,
            ,
            Work,01:00:00,2024-01-02,2024-01-02,,
            Activity type,Duration,Percent
            Work,01:00:00,2024-01-01,2024-01-01
            Work,02:00:00,100.00%
            Total,02:00

            """
        #expect(throws: ATimeLoggerImportError(issues: [.init(line: 4, kind: .entryAfterEnd),
                                                        .init(line: 6, kind: .entryAfterEnd)])) {
            try ATimeLoggerImporter.parse(Data(text.utf8), fileName: "x.csv", calendar: utc)
        }
    }

    @Test func doubledCarriageReturnsAreBlankLinesNotAnEnd() throws {
        let text = "Activity type,Duration,From,To,Comment,Tags\r\r\nWork,01:00:00,2024-01-02,2024-01-02,,\r\r\n"
            + "Work,01:00:00,2024-01-01,2024-01-01,,\r\r\n,\r\r\nActivity type,Duration,Percent\r\r\n"
        let imp = try ATimeLoggerImporter.parse(Data(text.utf8), fileName: "x.csv", calendar: utc)
        #expect(imp.entries.count == 2)
    }

    @Test func anAbsurdDurationIsPlacedWithoutCrashingOrOverlapping() throws {
        let text = "Activity type,Duration,From,To\nWork,9999999:59:59,2024-01-01,2024-01-01\n"
            + "Work,00:00:00,2024-01-01,2024-01-01\n"
        let imp = try ATimeLoggerImporter.parse(Data(text.utf8), fileName: "x.csv", calendar: utc)
        #expect(imp.entries.count == 2)
        #expect(!imp.hasSameTypeOverlap)
        #expect(imp.dateMismatchCount == 1)
    }

    @Test func reportsEveryBadRowWithItsLine() {
        let text = """
            Activity type,Duration,From,To,Comment,Tags
            Work,01:00:00,2024-01-01,2024-01-01,,
            Work,1:00,2024-01-01,2024-01-01,,
            ,01:00:00,2024-01-01,2024-01-01,,
            Work,01:61:00,2024-01-01,2024-01-01,,
            Work,01:00:00,2024-02-30,01/02/2024,,
            Work,01:00:00,2024-01-02,2024-01-01,,
            Work,01:00:00
            "Work
            Late",01:00:00,yesterday,2024-01-01,,
            ,
            Activity type,Duration,Percent
            Total,whatever
            """
        do {
            _ = try ATimeLoggerImporter.parse(Data(text.utf8), fileName: "x.csv", calendar: utc)
            Issue.record("expected an error")
        } catch let error as ATimeLoggerImportError {
            #expect(error.issues == [
                .init(line: 3, kind: .badDuration("1:00")),
                .init(line: 4, kind: .emptyTypeName),
                .init(line: 5, kind: .badDuration("01:61:00")),
                .init(line: 6, kind: .badDate(column: "From", value: "2024-02-30")),
                .init(line: 6, kind: .badDate(column: "To", value: "01/02/2024")),
                .init(line: 7, kind: .toBeforeFrom),
                .init(line: 8, kind: .missingColumns(found: 2, expected: 4)),
                .init(line: 9, kind: .badDate(column: "From", value: "yesterday")),
            ])
            #expect(error.description.hasPrefix("Line 3: invalid duration"))
        } catch {
            Issue.record("unexpected error \(error)")
        }
    }

    @Test func rejectsOtherFiles() {
        func issues(_ data: Data) -> [ATimeLoggerImportError.Issue] {
            do {
                _ = try ATimeLoggerImporter.parse(data, fileName: "x.csv", calendar: utc)
                return []
            } catch let error as ATimeLoggerImportError {
                return error.issues
            } catch {
                return []
            }
        }
        #expect(issues(Data("id,type,parent\n".utf8)) == [.init(line: 1, kind: .wrongHeader)])
        #expect(issues(Data()) == [.init(line: 1, kind: .wrongHeader)])
        #expect(issues(Data([0xFF, 0xFE, 0x41])) == [.init(line: 1, kind: .notUTF8)])
        #expect(issues(ATimeLoggerFixture.export([])) == [.init(line: 2, kind: .noEntries)])
        #expect(issues(Data("Activity type,Duration,From,To\n\"open\n".utf8))
                == [.init(line: 2, kind: .malformedCSV(.unterminatedQuote))])
    }

    @Test func groupsTypeNamesIgnoringCase() throws {
        let imp = try parse([
            Row(type: "work", seconds: 3600, from: "2024-01-01", to: "2024-01-01"),
            Row(type: "Work", seconds: 3600, from: "2024-01-01", to: "2024-01-01"),
        ])
        #expect(imp.types.map(\.name) == ["Work"])
        #expect(imp.entries.map(\.typeName) == ["Work", "Work"])
        #expect(!imp.hasSameTypeOverlap)
    }

    // MARK: Reconstruction

    @Test func crossMidnightEntryStartsOnFromAndEndsOnTo() throws {
        let imp = try parse([
            Row(type: "Sleep", seconds: 8 * 3600, from: "2024-01-01", to: "2024-01-02"),
            Row(type: "Work", seconds: 2 * 3600, from: "2024-01-01", to: "2024-01-01"),
        ])
        #expect(imp.crossMidnightCount == 1)
        #expect(imp.dateMismatchCount == 0)
        let sleep = imp.entries(of: "Sleep")[0]
        #expect(sleep.start >= at("2024-01-01T00:00:00Z") && sleep.start < at("2024-01-02T00:00:00Z"))
        #expect(sleep.end > at("2024-01-02T00:00:00Z") && sleep.end < at("2024-01-03T00:00:00Z"))
        #expect(sleep.end.timeIntervalSince(sleep.start) == 8 * 3600)
        #expect(sleep.start >= imp.entries(of: "Work")[0].start)
    }

    @Test func multiDayEntrySpansItsDates() throws {
        let imp = try parse([
            Row(type: "Work", seconds: 1800, from: "2024-01-04", to: "2024-01-04"),
            Row(type: "Trip", seconds: 50 * 3600, from: "2024-01-01", to: "2024-01-03"),
        ])
        #expect(imp.dateMismatchCount == 0)
        let trip = imp.entries(of: "Trip")[0]
        #expect(trip.start >= at("2024-01-01T00:00:00Z") && trip.start < at("2024-01-02T00:00:00Z"))
        #expect(trip.end > at("2024-01-03T00:00:00Z") && trip.end < at("2024-01-04T00:00:00Z"))
        #expect(trip.end.timeIntervalSince(trip.start) == 50 * 3600)
        #expect(imp.firstDay == at("2024-01-01T00:00:00Z"))
        #expect(imp.lastDay == at("2024-01-04T00:00:00Z"))
    }

    @Test func interleavedTypesKeepFileOrderAndChildStaysInsideParent() throws {
        // Newest first: in start order the day went Work, Coding, Coding, Gym, Work, Coding.
        let imp = try parse([
            Row(type: "Coding @ Work", seconds: 1800, from: "2024-05-06", to: "2024-05-06"),
            Row(type: "Work", seconds: 2 * 3600, from: "2024-05-06", to: "2024-05-06"),
            Row(type: "Gym", seconds: 3600, from: "2024-05-06", to: "2024-05-06"),
            Row(type: "Coding @ Work", seconds: 3600, from: "2024-05-06", to: "2024-05-06"),
            Row(type: "Coding @ Work", seconds: 1200, from: "2024-05-06", to: "2024-05-06"),
            Row(type: "Work", seconds: 3 * 3600, from: "2024-05-06", to: "2024-05-06"),
        ])
        #expect(imp.entries.map(\.typeName) == ["Work", "Coding @ Work", "Coding @ Work", "Gym", "Work", "Coding @ Work"])
        #expect(imp.entries.first?.start == at("2024-05-06T09:00:00Z"))
        #expect(zip(imp.entries, imp.entries.dropFirst()).allSatisfy { $0.start <= $1.start })
        #expect(!imp.hasSameTypeOverlap)
        #expect(imp.secondsOutside(child: "Coding @ Work", parent: "Work") == 0)
        #expect(imp.dateMismatchCount == 0)
    }

    @Test func anchorMovesEarlierWhenTheDayIsFull() throws {
        // 20 hours of one type on one day cannot start at 09:00.
        let rows = (0..<4).map { _ in Row(type: "Work", seconds: 5 * 3600, from: "2024-02-10", to: "2024-02-10") }
        let imp = try parse(rows)
        #expect(imp.dateMismatchCount == 0)
        #expect(!imp.hasSameTypeOverlap)
        #expect(imp.entries[0].start <= at("2024-02-10T04:00:00Z"))
        #expect(imp.entries[3].end <= at("2024-02-11T00:00:00Z"))
    }

    @Test func anchorHourIsConfigurable() throws {
        let imp = try parse([Row(type: "Work", seconds: 3600, from: "2024-02-10", to: "2024-02-10")], anchorHour: 14)
        #expect(imp.entries[0].start == at("2024-02-10T14:00:00Z"))
    }

    @Test func shortAndLongDaylightSavingDaysAreHonoured() throws {
        // 2024-03-10 has 23 hours in New York and 2024-11-03 has 25.
        let rows = [
            Row(type: "Work", seconds: 12 * 3600 + 1800, from: "2024-11-03", to: "2024-11-03"),
            Row(type: "Work", seconds: 12 * 3600, from: "2024-11-03", to: "2024-11-03"),
            Row(type: "Work", seconds: 11 * 3600, from: "2024-03-10", to: "2024-03-10"),
            Row(type: "Work", seconds: 11 * 3600 + 1800, from: "2024-03-10", to: "2024-03-10"),
        ]
        let imp = try parse(rows, calendar: newYork)
        #expect(imp.dateMismatchCount == 0)
        #expect(!imp.hasSameTypeOverlap)
        let march = imp.entries.filter { $0.start < at("2024-06-01T00:00:00Z") }
        #expect(march.first!.start >= at("2024-03-10T00:00:00-05:00"))
        #expect(march.last!.end <= at("2024-03-11T00:00:00-04:00"))
        let november = imp.entries.filter { $0.start > at("2024-06-01T00:00:00Z") }
        #expect(november.first!.start >= at("2024-11-03T00:00:00-04:00"))
        #expect(november.last!.end <= at("2024-11-04T00:00:00-05:00"))
        // The anchor is 09:00 on the wall clock, not nine hours after midnight.
        let single = try parse([Row(type: "Work", seconds: 600, from: "2024-03-10", to: "2024-03-10")], calendar: newYork)
        #expect(single.entries[0].start == at("2024-03-10T09:00:00-04:00"))
    }

    @Test func impossibleEntriesAreCountedButNeverOverlap() throws {
        // 26 hours of one type on one ordinary day: something must spill, and it must not overlap.
        let rows = [
            Row(type: "Work", seconds: 13 * 3600, from: "2024-02-10", to: "2024-02-10"),
            Row(type: "Work", seconds: 13 * 3600, from: "2024-02-10", to: "2024-02-10"),
        ]
        let imp = try parse(rows)
        #expect(imp.dateMismatchCount == 1)
        #expect(!imp.hasSameTypeOverlap)
        #expect(imp.entries.allSatisfy { $0.end.timeIntervalSince($0.start) == 13 * 3600 })
    }

    @Test func orderIsRelaxedOnlyWhereItBreaksTheDates() throws {
        // File order says Late started before Short, but Late runs one hour past midnight, so it
        // started after 23:00 and Short (two hours, same day) cannot follow it. Only that pair's
        // order gives way.
        let rows = [
            Row(type: "After", seconds: 600, from: "2024-02-10", to: "2024-02-10"),
            Row(type: "Short", seconds: 2 * 3600, from: "2024-02-10", to: "2024-02-10"),
            Row(type: "Late", seconds: 3600, from: "2024-02-10", to: "2024-02-11"),
            Row(type: "Early", seconds: 600, from: "2024-02-10", to: "2024-02-10"),
        ]
        let imp = try parse(rows)
        #expect(imp.dateMismatchCount == 0)
        #expect(!imp.hasSameTypeOverlap)
        let start = Dictionary(uniqueKeysWithValues: imp.entries.map { ($0.typeName, $0.start) })
        #expect(start["Early"]! <= start["Late"]!)
        #expect(start["Early"]! <= start["Short"]!)
        #expect(start["Short"]! <= start["After"]!)
        #expect(imp.entries(of: "Short")[0].end <= at("2024-02-11T00:00:00Z"))
    }

    @Test func layoutReportsRelaxedEdges() {
        var clock = DayClock(timeZone: TimeZone(identifier: "UTC")!)
        let day = Timestamp.days(fromCivil: 2024, 2, 10)
        let items = [
            ATimeLoggerLayout.Item(typeIndex: 0, duration: 3600, fromDay: day, toDay: day + 1),
            ATimeLoggerLayout.Item(typeIndex: 1, duration: 7200, fromDay: day, toDay: day),
        ]
        let result = ATimeLoggerLayout.layout(items, clock: &clock, anchorHour: 9)
        #expect(result.relaxedEdges == 1)
        #expect(result.dateMismatchCount == 0)
        #expect(ATimeLoggerLayout.layout([], clock: &clock, anchorHour: 9).starts.isEmpty)
    }

    @Test func entryAfterAnImpossibleOneIsNotDraggedOffItsDates() throws {
        // A one-second tap that overlapped a same-type entry crossing midnight cannot stay on its
        // day without overlapping; the entry after it in file order must still keep its dates.
        let rows = [
            Row(type: "Coding", seconds: 900, from: "2024-02-10", to: "2024-02-11"),
            Row(type: "Work", seconds: 1, from: "2024-02-10", to: "2024-02-10"),
            Row(type: "Work", seconds: 1800, from: "2024-02-10", to: "2024-02-11"),
        ]
        let imp = try parse(rows)
        #expect(imp.dateMismatchCount == 1)
        #expect(!imp.hasSameTypeOverlap)
        let coding = imp.entries(of: "Coding")[0]
        #expect(coding.start < at("2024-02-11T00:00:00Z") && coding.end > at("2024-02-11T00:00:00Z"))
    }

    @Test(arguments: [("UTC", UInt64(1)), ("America/New_York", 2), ("Europe/Berlin", 3), ("Australia/Lord_Howe", 4),
                      ("America/New_York", 5)])
    func reconstructsAnyRealisticScheduleWithoutMismatches(zone: String, seed: UInt64) throws {
        let calendar = ATimeLoggerFixture.calendar(zone)
        let schedule = ATimeLoggerFixture.randomSchedule(days: 400, startingAt: DateComponents(year: 2023, month: 1, day: 1),
                                                         calendar: calendar, seed: seed)
        let rows = ATimeLoggerFixture.rows(for: schedule, calendar: calendar)
        let imp = try parse(rows, calendar: calendar)

        #expect(imp.entries.count == rows.count)
        #expect(imp.dateMismatchCount == 0)
        #expect(!imp.hasSameTypeOverlap)
        #expect(imp.crossMidnightCount == rows.count { $0.from != $0.to })
        #expect(imp.crossMidnightCount > 0)
        for type in Set(rows.map(\.type)) {
            let expected = rows.filter { $0.type == type }.map(\.seconds).sorted()
            #expect(imp.entries(of: type).map { Int($0.end.timeIntervalSince($0.start)) }.sorted() == expected)
        }
        // Every entry lands on the dates the file gives it.
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = calendar.timeZone
        f.dateFormat = "yyyy-MM-dd"
        var expectedDates: [String: Int] = [:]
        for r in rows { expectedDates["\(r.type) \(r.seconds) \(r.from) \(r.to)", default: 0] += 1 }
        for e in imp.entries {
            let lastSecond = e.end > e.start ? e.end.addingTimeInterval(-1) : e.end
            let key = "\(e.typeName) \(Int(e.end.timeIntervalSince(e.start))) \(f.string(from: e.start)) \(f.string(from: lastSecond))"
            expectedDates[key, default: 0] -= 1
        }
        #expect(expectedDates.values.allSatisfy { $0 == 0 })

        let coding = imp.entries(of: "Coding @ Work").reduce(0) { $0 + Int($1.end.timeIntervalSince($1.start)) }
        let outside = imp.secondsOutside(child: "Coding @ Work", parent: "Work")
        #expect(outside == 0, "child outside parent: \(outside) of \(coding) s")
        #expect(imp.types.first { $0.name == "Coding @ Work" }?.suggestedParentName == "Work")
    }

    // MARK: Type summaries

    @Test func typesAreSortedByEntryCountWithTotals() throws {
        let imp = try parse([
            Row(type: "B", seconds: 60, from: "2024-01-01", to: "2024-01-01"),
            Row(type: "A", seconds: 7200, from: "2024-01-01", to: "2024-01-01"),
            Row(type: "B", seconds: 60, from: "2024-01-01", to: "2024-01-01"),
            Row(type: "C", seconds: 30, from: "2024-01-02", to: "2024-01-02"),
            Row(type: "C", seconds: 30, from: "2024-01-02", to: "2024-01-02"),
            Row(type: "C", seconds: 30, from: "2024-01-02", to: "2024-01-02"),
        ])
        #expect(imp.types.map(\.name) == ["C", "B", "A"])
        #expect(imp.types.map(\.entryCount) == [3, 2, 1])
        #expect(imp.types.map(\.totalSeconds) == [90, 120, 7200])
    }

    @Test func suggestsParentFromNameIgnoringCase() throws {
        let imp = try parse([
            Row(type: "Reading @ home", seconds: 3600, from: "2024-01-02", to: "2024-01-02"),
            Row(type: "Home", seconds: 600, from: "2024-01-01", to: "2024-01-01"),
            Row(type: "Email @ Office", seconds: 600, from: "2024-01-01", to: "2024-01-01"),
        ])
        let suggestions = Dictionary(uniqueKeysWithValues: imp.types.map { ($0.name, $0.suggestedParentName) })
        #expect(suggestions["Reading @ home"] == "Home")
        #expect(suggestions["Email @ Office"] == .some(nil))
        #expect(suggestions["Home"] == .some(nil))
    }

    @Test func suggestsParentFromContainedTime() throws {
        // Newest first. Focus always starts right after Desk and is shorter, so it lies inside it.
        // Walk happens on days of its own, so it is inside nothing.
        var rows: [Row] = (1...9).reversed().map {
            let date = String(format: "2024-02-%02d", $0)
            return Row(type: "Walk", seconds: 1800, from: date, to: date)
        }
        for day in (1...9).reversed() {
            let date = String(format: "2024-01-%02d", day)
            rows.append(Row(type: "Focus", seconds: 3000, from: date, to: date))
            rows.append(Row(type: "Desk", seconds: 4 * 3600, from: date, to: date))
        }
        let imp = try parse(rows)
        let suggestions = Dictionary(uniqueKeysWithValues: imp.types.map { ($0.name, $0.suggestedParentName) })
        #expect(imp.secondsOutside(child: "Focus", parent: "Desk") == 0)
        #expect(suggestions["Focus"] == "Desk")
        #expect(suggestions["Desk"] == .some(nil))
        #expect(suggestions["Walk"] == .some(nil))
    }

    @Test func neverSuggestsAParentThatGetsAParent() throws {
        let imp = try parse([
            Row(type: "C @ B", seconds: 600, from: "2024-01-01", to: "2024-01-01"),
            Row(type: "B", seconds: 1200, from: "2024-01-01", to: "2024-01-01"),
            Row(type: "B @ A", seconds: 600, from: "2024-01-01", to: "2024-01-01"),
            Row(type: "A", seconds: 3600, from: "2024-01-01", to: "2024-01-01"),
        ])
        for t in imp.types {
            if let p = t.suggestedParentName {
                #expect(imp.types.first { $0.name == p }?.suggestedParentName == nil)
            }
        }
        #expect(imp.types.first { $0.name == "C @ B" }?.suggestedParentName == "B")
        #expect(imp.types.first { $0.name == "B @ A" }?.suggestedParentName == "A")
    }

    @Test func nestedContainmentFallsBackToTheOuterType() throws {
        // In start order: Big, Mid, Small, all at the same moment, each shorter than the last.
        // Small fits Mid most tightly, but Mid itself goes under Big, so Small goes under Big too.
        let imp = try parse([
            Row(type: "Small", seconds: 3600, from: "2024-01-01", to: "2024-01-01"),
            Row(type: "Mid", seconds: 2 * 3600, from: "2024-01-01", to: "2024-01-01"),
            Row(type: "Big", seconds: 4 * 3600, from: "2024-01-01", to: "2024-01-01"),
        ])
        let s = Dictionary(uniqueKeysWithValues: imp.types.map { ($0.name, $0.suggestedParentName) })
        #expect(s["Mid"] == "Big")
        #expect(s["Small"] == "Big")
        #expect(s["Big"] == .some(nil))
    }

    @Test func parentNameComesFromTheLastAtSign() {
        #expect(ATimeLoggerImporter.parentNameFromTypeName("Coding @ Work") == "Work")
        #expect(ATimeLoggerImporter.parentNameFromTypeName("a @ b @ c") == "c")
        #expect(ATimeLoggerImporter.parentNameFromTypeName("me@home") == nil)
        #expect(ATimeLoggerImporter.parentNameFromTypeName(" @ b") == nil)
        #expect(ATimeLoggerImporter.parentNameFromTypeName("a @ ") == nil)
    }
}
