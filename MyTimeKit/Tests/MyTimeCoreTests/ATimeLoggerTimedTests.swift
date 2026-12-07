import Foundation
import Testing
@testable import MyTimeCore

/// aTimeLogger's export with a start and a finish time per entry. All input here is made up.
@Suite struct ATimeLoggerTimedTests {
    typealias Row = ATimeLoggerFixture.TimedRow
    let utc = ATimeLoggerFixture.calendar("UTC")
    let newYork = ATimeLoggerFixture.calendar("America/New_York")
    let tokyo = ATimeLoggerFixture.calendar("Asia/Tokyo")

    func at(_ iso: String) -> Date { Timestamp.parse(iso)! }

    func parse(_ rows: [Row], calendar: Calendar) throws -> ATimeLoggerImport {
        try ATimeLoggerImporter.parse(ATimeLoggerFixture.timedExport(rows), fileName: "report.csv", calendar: calendar)
    }

    func issues(_ text: String, calendar: Calendar? = nil) -> [ATimeLoggerImportError.Issue] {
        do {
            _ = try ATimeLoggerImporter.parse(Data(text.utf8), fileName: "report.csv", calendar: calendar ?? utc)
            return []
        } catch let error as ATimeLoggerImportError {
            return error.issues
        } catch {
            Issue.record("unexpected error \(error)")
            return []
        }
    }

    /// Two days, newest first, as the app writes them.
    let sample: [Row] = [
        Row(type: "Work", start: "2025-01-15T14:05", finish: "2025-01-15T18:20:41"),
        Row(type: "Coding @ Work", start: "2025-01-15T09:40:00", finish: "2025-01-15T10:25:30", comment: "parser"),
        Row(type: "Work", start: "2025-01-15T09:10:30", finish: "2025-01-15T11:32:10"),
        Row(type: "Work", start: "2025-01-14T22:40:20", finish: "2025-01-15T00:10:35"),
    ]

    // MARK: Times

    @Test func entriesAreImportedAtTheTimesTheFileGives() throws {
        let imp = try parse(sample, calendar: newYork)

        #expect(imp.hasClockTimes)
        #expect(imp.entries == [
            .init(typeName: "Work", start: at("2025-01-14T22:40:20-05:00"), end: at("2025-01-15T00:10:35-05:00"), comment: ""),
            .init(typeName: "Work", start: at("2025-01-15T09:10:30-05:00"), end: at("2025-01-15T11:32:10-05:00"), comment: ""),
            .init(typeName: "Coding @ Work", start: at("2025-01-15T09:40:00-05:00"), end: at("2025-01-15T10:25:30-05:00"),
                  comment: "parser"),
            .init(typeName: "Work", start: at("2025-01-15T14:05:00-05:00"), end: at("2025-01-15T18:20:41-05:00"), comment: ""),
        ])
        #expect(imp.types == [
            .init(name: "Work", entryCount: 3, totalSeconds: 5415 + 8500 + 15341, suggestedParentName: nil),
            .init(name: "Coding @ Work", entryCount: 1, totalSeconds: 2730, suggestedParentName: "Work"),
        ])
        #expect(imp.firstDay == at("2025-01-14T00:00:00-05:00"))
        #expect(imp.lastDay == at("2025-01-15T00:00:00-05:00"))
        #expect(imp.crossMidnightCount == 1)
        #expect(imp.dateMismatchCount == 0)
        #expect(imp.lineCount == 5)
        #expect(imp.fileName == "report.csv")
        #expect(imp.fileSHA256.count == 64)
    }

    @Test func theSameFileInAnotherZoneIsTheSameWallClockTimesThere() throws {
        let inTokyo = try parse(sample, calendar: tokyo)
        #expect(inTokyo.entries.first?.start == at("2025-01-14T22:40:20+09:00"))
        #expect(inTokyo.entries.last?.end == at("2025-01-15T18:20:41+09:00"))
    }

    @Test func secondsMayBeLeftOffAndASpaceMayStandForT() throws {
        let imp = try parse([
            Row(type: "A", start: "2024-05-02 09:00", finish: "2024-05-02 09:30:15"),
            Row(type: "A", start: "2024-05-01T08:00", finish: "2024-05-01T08:45"),
        ], calendar: utc)
        #expect(imp.entries.map(\.start) == [at("2024-05-01T08:00:00Z"), at("2024-05-02T09:00:00Z")])
        #expect(imp.entries.map(\.end) == [at("2024-05-01T08:45:00Z"), at("2024-05-02T09:30:15Z")])
    }

    @Test func aTimeWrittenWithAZoneIsThatInstantWhateverTheCalendar() throws {
        let imp = try parse([
            Row(type: "A", start: "2024-05-01T12:00+02:00", finish: "2024-05-01T12:30:00.250+0200"),
            Row(type: "A", start: "2024-05-01T08:00:00Z", finish: "2024-05-01T09:00:00Z"),
        ], calendar: tokyo)
        #expect(imp.entries.map(\.start) == [at("2024-05-01T08:00:00Z"), at("2024-05-01T10:00:00Z")])
        #expect(imp.entries.map(\.end) == [at("2024-05-01T09:00:00Z"), at("2024-05-01T10:30:00Z")])
    }

    @Test func fileOrderDoesNotMatter() throws {
        let sorted = try parse(sample, calendar: utc)
        let shuffled = try parse([sample[2], sample[0], sample[3], sample[1]], calendar: utc)
        #expect(shuffled.entries == sorted.entries)
        #expect(shuffled.types == sorted.types)
    }

    @Test func entriesStartingInTheSameSecondKeepTheOrderTheyWereRecordedIn() throws {
        // Newest first in the file, so B was recorded before A.
        let imp = try parse([
            Row(type: "A", start: "2024-05-01T08:00:00", finish: "2024-05-01T08:10:00"),
            Row(type: "B", start: "2024-05-01T08:00:00", finish: "2024-05-01T09:00:00"),
        ], calendar: utc)
        #expect(imp.entries.map(\.typeName) == ["B", "A"])
    }

    // MARK: Clock changes

    @Test func aReadingInARepeatedHourIsItsFirstOccurrence() throws {
        // Clocks in New York went from 02:00 back to 01:00 on 2024-11-03.
        let imp = try parse([Row(type: "A", start: "2024-11-03T01:30:00", finish: "2024-11-03T01:45:00")], calendar: newYork)
        #expect(imp.entries[0].start == at("2024-11-03T01:30:00-04:00"))
        #expect(imp.entries[0].end == at("2024-11-03T01:45:00-04:00"))
    }

    @Test func aFinishInARepeatedHourIsNotBeforeTheStart() throws {
        let imp = try parse([
            // Read at face value the finish is before the start; it is the second 01:10.
            Row(type: "B", start: "2024-11-03T01:50:00", finish: "2024-11-03T01:10:00"),
            Row(type: "A", start: "2024-11-03T00:30:00", finish: "2024-11-03T01:20:00"),
        ], calendar: newYork)
        #expect(imp.entries[0].end == at("2024-11-03T01:20:00-04:00"))
        #expect(imp.entries[1].start == at("2024-11-03T01:50:00-04:00"))
        #expect(imp.entries[1].end == at("2024-11-03T01:10:00-05:00"))
        #expect(imp.entries[1].end.timeIntervalSince(imp.entries[1].start) == 20 * 60)
    }

    @Test func aFinishInASkippedHourMovesPastTheChange() throws {
        // Clocks in New York went from 02:00 to 03:00 on 2024-03-10.
        let imp = try parse([Row(type: "A", start: "2024-03-10T01:30:00", finish: "2024-03-10T02:30:00")], calendar: newYork)
        #expect(imp.entries[0].start == at("2024-03-10T01:30:00-05:00"))
        #expect(imp.entries[0].end == at("2024-03-10T03:30:00-04:00"))
    }

    /// A reading the clocks skipped comes from a file written in another zone. The row is still
    /// an entry, as long as the difference between its readings: the start is not pushed past
    /// the finish, which would refuse the whole file.
    @Test func aStartInASkippedHourKeepsTheEntryItsLength() throws {
        let imp = try parse([
            Row(type: "B", start: "2024-03-10T02:30", finish: "2024-03-10T05:00"),
            Row(type: "A", start: "2024-03-10T02:30", finish: "2024-03-10T03:10"),
        ], calendar: newYork)
        #expect(imp.entries.map(\.start) == [at("2024-03-10T01:30:00-05:00"), at("2024-03-10T01:30:00-05:00")])
        #expect(imp.entries.map(\.end) == [at("2024-03-10T03:10:00-04:00"), at("2024-03-10T05:00:00-04:00")])
        let minutes: [TimeInterval] = imp.entries.map { $0.end.timeIntervalSince($0.start) / 60 }
        #expect(minutes == [40, 150])
    }

    @Test func anEntryIsNotTakenToSpanTheChangeUnlessItsTimesSaySo() throws {
        // 01:40 is read as the second 01:40, half an hour before 02:10, not the first, ninety minutes before.
        let imp = try parse([Row(type: "A", start: "2024-11-03T01:40", finish: "2024-11-03T02:10")], calendar: newYork)
        #expect(imp.entries[0].start == at("2024-11-03T01:40:00-05:00"))
        #expect(imp.entries[0].end == at("2024-11-03T02:10:00-05:00"))
        // Here the times do say so: nothing shorter than four and a half hours fits.
        let long = try parse([Row(type: "A", start: "2024-11-03T00:30", finish: "2024-11-03T04:00")], calendar: newYork)
        #expect(long.entries[0].end.timeIntervalSince(long.entries[0].start) == 4.5 * 3600)
    }

    /// The file lists entries newest first, so a reading that goes up from one row to the next
    /// older one has passed from the second occurrence of the hour to the first.
    @Test func fileOrderTellsTheTwoOccurrencesOfARepeatedHourApart() throws {
        let imp = try parse([
            Row(type: "A", start: "2024-11-03T01:40", finish: "2024-11-03T01:55"),
            Row(type: "B", start: "2024-11-03T01:10", finish: "2024-11-03T01:40"),
            Row(type: "A", start: "2024-11-03T01:50", finish: "2024-11-03T01:58"),
            Row(type: "B", start: "2024-11-03T01:20", finish: "2024-11-03T01:50"),
        ], calendar: newYork)
        #expect(imp.entries.map(\.start) == [
            at("2024-11-03T01:20:00-04:00"), at("2024-11-03T01:50:00-04:00"),
            at("2024-11-03T01:10:00-05:00"), at("2024-11-03T01:40:00-05:00"),
        ])
        let minutes: [TimeInterval] = imp.entries.map { $0.end.timeIntervalSince($0.start) / 60 }
        #expect(minutes == [30, 8, 30, 15])
        #expect(!imp.hasSameTypeOverlap)
    }

    @Test func aDayTheClocksSkippedAndTimesBefore1970() throws {
        // Samoa went from the end of 2011-12-29 straight to 2011-12-31.
        let apia = ATimeLoggerFixture.calendar("Pacific/Apia")
        let imp = try parse([
            Row(type: "B", start: "2011-12-30T09:00", finish: "2011-12-30T10:30"),
            Row(type: "A", start: "2011-12-29T23:00", finish: "2011-12-31T01:00"),
        ], calendar: apia)
        #expect(imp.entries[0].start == at("2011-12-29T23:00:00-10:00"))
        #expect(imp.entries[0].end == at("2011-12-31T01:00:00+14:00"))
        #expect(imp.entries[0].end.timeIntervalSince(imp.entries[0].start) == 2 * 3600)
        #expect(imp.entries[1].end.timeIntervalSince(imp.entries[1].start) == 90 * 60)

        // London kept summer time through the winter of 1969.
        let london = ATimeLoggerFixture.calendar("Europe/London")
        let old = try parse([Row(type: "A", start: "1969-12-31T23:30", finish: "1970-01-01T00:30:15")], calendar: london)
        #expect(old.entries[0].start == at("1969-12-31T23:30:00+01:00"))
        #expect(old.entries[0].end == at("1970-01-01T00:30:15+01:00"))
    }

    @Test func wallClockInstantsAroundAChange() {
        let clock = WallClock(zone: TimeZone(identifier: "America/New_York")!)
        func reading(_ text: String) -> Int {
            guard case let .local(seconds)? = WallTime(text) else { preconditionFailure(text) }
            return seconds
        }
        func unix(_ iso: String) -> Int { Int(at(iso).timeIntervalSince1970) }
        #expect(clock.instants(showing: reading("2024-07-01T12:00")) == [unix("2024-07-01T12:00:00-04:00")])
        #expect(clock.instants(showing: reading("2024-01-01T12:00")) == [unix("2024-01-01T12:00:00-05:00")])
        #expect(clock.instants(showing: reading("2024-11-03T01:00:00"))
                == [unix("2024-11-03T01:00:00-04:00"), unix("2024-11-03T01:00:00-05:00")])
        #expect(clock.instants(showing: reading("2024-11-03T01:59:59"))
                == [unix("2024-11-03T01:59:59-04:00"), unix("2024-11-03T01:59:59-05:00")])
        #expect(clock.instants(showing: reading("2024-11-03T00:59:59")) == [unix("2024-11-03T00:59:59-04:00")])
        #expect(clock.instants(showing: reading("2024-11-03T02:00:00")) == [unix("2024-11-03T02:00:00-05:00")])
        #expect(clock.instants(showing: reading("2024-03-10T02:00:00")).isEmpty)
        #expect(clock.instants(showing: reading("2024-03-10T02:59:59")).isEmpty)
        #expect(clock.candidates(for: reading("2024-03-10T02:30:00"))
                == [unix("2024-03-10T01:30:00-05:00"), unix("2024-03-10T03:30:00-04:00")])
        #expect(clock.candidates(for: reading("2024-11-03T01:30:00")) == clock.instants(showing: reading("2024-11-03T01:30:00")))
        #expect(clock.instants(showing: reading("2024-03-10T01:59:59")) == [unix("2024-03-10T01:59:59-05:00")])
        #expect(clock.instants(showing: reading("2024-03-10T03:00:00")) == [unix("2024-03-10T03:00:00-04:00")])
        // A change a few hours away, on either side, does not disturb an ordinary reading.
        #expect(clock.instants(showing: reading("2024-03-09T20:00:00")) == [unix("2024-03-09T20:00:00-05:00")])
        #expect(clock.instants(showing: reading("2024-03-10T09:00:00")) == [unix("2024-03-10T09:00:00-04:00")])
    }

    /// Every instant of fifteen years, an hour and a bit apart, written as a wall-clock reading
    /// and read back, in zones that change their clocks at different times and by different
    /// amounts. The years take in the day Samoa skipped in 2011.
    @Test(arguments: ["America/New_York", "Europe/London", "Australia/Lord_Howe", "Asia/Kathmandu", "Asia/Tokyo",
                      "America/St_Johns", "Pacific/Apia"])
    func aReadingMapsBackToTheInstantItCameFrom(zoneName: String) {
        let zone = TimeZone(identifier: zoneName)!
        let clock = WallClock(zone: zone)
        var instant = Int(at("2010-01-01T00:00:00Z").timeIntervalSince1970)
        let end = Int(at("2025-01-01T00:00:00Z").timeIntervalSince1970)
        var failures = 0
        while instant < end {
            let reading = instant + zone.secondsFromGMT(for: Date(timeIntervalSince1970: TimeInterval(instant)))
            let found = clock.instants(showing: reading)
            if !found.contains(instant) || found.count > 2 || found != clock.candidates(for: reading) { failures += 1 }
            instant += 3_907
        }
        #expect(failures == 0)
    }

    // MARK: A whole history

    @Test(arguments: [("Asia/Tokyo", UInt64(1)), ("UTC", UInt64(2)), ("Asia/Kathmandu", UInt64(3))])
    func aScheduleComesBackExactly(zoneName: String, seed: UInt64) throws {
        let calendar = ATimeLoggerFixture.calendar(zoneName)
        let schedule = ATimeLoggerFixture.randomSchedule(
            days: 400, startingAt: DateComponents(year: 2022, month: 9, day: 1), calendar: calendar, seed: seed)
        let imp = try parse(ATimeLoggerFixture.timedRows(for: schedule, calendar: calendar), calendar: calendar)

        struct Span: Hashable { var type: String; var start: Int; var end: Int }
        let expected = schedule.spans.map { Span(type: $0.type, start: $0.start, end: $0.end) }
        let got = imp.entries.map {
            Span(type: $0.typeName, start: Int($0.start.timeIntervalSince1970), end: Int($0.end.timeIntervalSince1970))
        }
        #expect(got.count == expected.count)
        #expect(Dictionary(grouping: got, by: \.self).mapValues(\.count)
                == Dictionary(grouping: expected, by: \.self).mapValues(\.count))
        #expect(got.map(\.start) == got.map(\.start).sorted())
        #expect(imp.hasClockTimes)
        // Coding was recorded inside work, and stays there: nothing was moved.
        #expect(imp.secondsOutside(child: "Coding @ Work", parent: "Work") == 0)
        #expect(imp.types.first { $0.name == "Coding @ Work" }?.suggestedParentName == "Work")
    }

    /// Where the clocks change, every entry comes back exactly unless one of its own readings is
    /// in a repeated hour, and then it is at most that hour off.
    @Test(arguments: [UInt64(4), 5, 6, 7])
    func aScheduleInAZoneThatChangesItsClocks(seed: UInt64) throws {
        let schedule = ATimeLoggerFixture.randomSchedule(
            days: 800, startingAt: DateComponents(year: 2022, month: 9, day: 1), calendar: newYork, seed: seed)
        let imp = try parse(ATimeLoggerFixture.timedRows(for: schedule, calendar: newYork), calendar: newYork)
        #expect(imp.entries.count == schedule.spans.count)

        struct Span: Hashable { var type: String; var start: Int; var end: Int }
        let clock = WallClock(zone: newYork.timeZone)
        func isRepeated(_ instant: Int) -> Bool {
            let reading = instant + newYork.timeZone.secondsFromGMT(for: Date(timeIntervalSince1970: TimeInterval(instant)))
            return clock.instants(showing: reading).count == 2
        }
        var got = Dictionary(grouping: imp.entries.map {
            Span(type: $0.typeName, start: Int($0.start.timeIntervalSince1970), end: Int($0.end.timeIntervalSince1970))
        }, by: \.self).mapValues(\.count)
        var unsure = 0
        for span in schedule.spans {
            if isRepeated(span.start) || isRepeated(span.end) {
                unsure += 1
            } else {
                let key = Span(type: span.type, start: span.start, end: span.end)
                #expect(got[key, default: 0] > 0, "\(key)")
                got[key, default: 0] -= 1
            }
        }
        // What is left over is the entries with a reading in a repeated hour, and nothing else.
        #expect(got.values.reduce(0, +) == unsure)
        let total = schedule.spans.reduce(0) { $0 + $1.end - $1.start }
        let imported = imp.entries.reduce(0) { $0 + Int($1.end.timeIntervalSince($1.start)) }
        #expect(abs(imported - total) <= unsure * 3600)
    }

    // MARK: Types

    @Test func entriesOfOneTypeMayOverlapAndAreCountedOnceInItsTotal() throws {
        let imp = try parse([
            Row(type: "Work", start: "2024-05-01T10:00:00", finish: "2024-05-01T10:30:00"),
            Row(type: "Work", start: "2024-05-01T09:30:00", finish: "2024-05-01T11:00:00"),
            Row(type: "Work", start: "2024-05-01T09:00:00", finish: "2024-05-01T10:00:00"),
        ], calendar: utc)
        // Nothing is moved or merged.
        #expect(imp.entries.map(\.start) == ["09:00", "09:30", "10:00"].map { at("2024-05-01T\($0):00Z") })
        #expect(imp.entries.map(\.end) == ["10:00", "11:00", "10:30"].map { at("2024-05-01T\($0):00Z") })
        #expect(imp.hasSameTypeOverlap)
        #expect(imp.types == [.init(name: "Work", entryCount: 3, totalSeconds: 2 * 3600, suggestedParentName: nil)])
    }

    @Test func namesThatDifferOnlyInCaseAreOneTypeWithTheEarliestSpelling() throws {
        let imp = try parse([
            Row(type: "WORK", start: "2024-05-02T09:00:00", finish: "2024-05-02T10:00:00"),
            Row(type: "Work", start: "2024-05-01T09:00:00", finish: "2024-05-01T10:00:00"),
        ], calendar: utc)
        #expect(imp.types.map(\.name) == ["Work"])
        #expect(imp.entries.map(\.typeName) == ["Work", "Work"])
    }

    @Test func aTypeRecordedInsideAnotherIsSuggestedAsItsChild() throws {
        let imp = try parse([
            Row(type: "Review", start: "2024-05-02T09:30:00", finish: "2024-05-02T10:30:00"),
            Row(type: "Office", start: "2024-05-02T09:00:00", finish: "2024-05-02T17:00:00"),
            Row(type: "Gym", start: "2024-05-01T18:00:00", finish: "2024-05-01T19:00:00"),
            Row(type: "Review", start: "2024-05-01T10:00:00", finish: "2024-05-01T11:00:00"),
            Row(type: "Office", start: "2024-05-01T09:00:00", finish: "2024-05-01T17:00:00"),
        ], calendar: utc)
        let parents = Dictionary(uniqueKeysWithValues: imp.types.map { ($0.name, $0.suggestedParentName) })
        #expect(parents == ["Office": nil, "Review": "Office", "Gym": nil])
    }

    @Test func typesCanBeLeftOut() throws {
        let imp = try parse(sample, calendar: utc)
        let kept = imp.excluding(typeNames: ["coding @ work"], calendar: utc)
        #expect(kept.hasClockTimes)
        #expect(kept.entries == imp.entries.filter { $0.typeName == "Work" })
        #expect(kept.types.map(\.name) == ["Work"])
    }

    // MARK: The file

    @Test func theHeaderMayVaryInCaseAndTheLastColumnsMayBeMissing() throws {
        let text = "\u{FEFF}Type, Start ,FINISH\nWork,2024-05-01T09:00:00,2024-05-01T10:00:00\n\n,,\nRest,2024-05-01T10:00,2024-05-01T10:05\n"
        let imp = try ATimeLoggerImporter.parse(Data(text.utf8), fileName: "report.csv", calendar: utc)
        #expect(imp.entries.map(\.typeName) == ["Work", "Rest"])
        #expect(imp.entries.map(\.comment) == ["", ""])
        #expect(imp.lineCount == 5)
        #expect(detectImportFileKind(Data(text.utf8)) == .aTimeLogger)
    }

    @Test func commentsAreKeptAsWritten() throws {
        let imp = try parse([
            Row(type: "Work", start: "2024-05-01T09:00:00", finish: "2024-05-01T10:00:00", comment: " said \"hi\",\nthen left "),
        ], calendar: utc)
        #expect(imp.entries[0].comment == " said \"hi\",\nthen left ")
    }

    @Test func aZeroLengthEntryIsKept() throws {
        let imp = try parse([Row(type: "Tap", start: "2024-05-01T09:00:00", finish: "2024-05-01T09:00")], calendar: utc)
        #expect(imp.entries.count == 1)
        #expect(imp.entries[0].start == imp.entries[0].end)
        #expect(imp.crossMidnightCount == 0)
    }

    @Test func anEntryThatStopsAtMidnightDoesNotCrossIt() throws {
        let imp = try parse([
            Row(type: "A", start: "2024-05-02T23:00:00", finish: "2024-05-03T00:00:01"),
            Row(type: "A", start: "2024-05-01T23:00:00", finish: "2024-05-02T00:00:00"),
        ], calendar: utc)
        #expect(imp.crossMidnightCount == 1)
        #expect(imp.lastDay == at("2024-05-03T00:00:00Z"))
    }

    /// The last day is the last one with time on it, which is where History opens after the import.
    @Test func theLastDayIsNotTheDayAfterAnEntryThatStopsAtMidnight() throws {
        let imp = try parse([
            Row(type: "B", start: "2024-05-01T23:00", finish: "2024-05-02T00:00"),
            Row(type: "A", start: "2024-05-01T09:00", finish: "2024-05-01T10:00"),
        ], calendar: newYork)
        #expect(imp.firstDay == at("2024-05-01T00:00:00-04:00"))
        #expect(imp.lastDay == at("2024-05-01T00:00:00-04:00"))
        #expect(imp.excluding(typeNames: [], calendar: newYork).lastDay == at("2024-05-01T00:00:00-04:00"))
        #expect(imp.excluding(typeNames: ["A"], calendar: newYork).lastDay == at("2024-05-01T00:00:00-04:00"))
        // A tap at midnight is on the day it was made.
        let tap = try parse([Row(type: "A", start: "2024-05-02T00:00", finish: "2024-05-02T00:00")], calendar: newYork)
        #expect(tap.lastDay == at("2024-05-02T00:00:00-04:00"))
        #expect(tap.excluding(typeNames: [], calendar: newYork).lastDay == at("2024-05-02T00:00:00-04:00"))
    }

    @Test func aFractionNeedsSeconds() {
        #expect(WallTime("2024-05-01T09:00.5") == nil)
        #expect(WallTime("2024-05-01T09:00.5Z") == nil)
        #expect(WallTime("2024-05-01T09:00:00.") == nil)
        #expect(WallTime("2024-05-01T09:00:07.25") == WallTime("2024-05-01T09:00:07"))
        #expect(WallTime("2024-05-01T9:00") == nil)
        #expect(WallTime("2024-05-01T09:00é") == nil)
        #expect(WallTime("") == nil)
    }

    @Test func everyBadRowIsReportedWithItsLine() {
        let text = """
            type,start,finish,comment,tags
            Work,2024-05-01T09:00:00,2024-05-01T10:00:00,,
            ,2024-05-01T09:00:00,2024-05-01T10:00:00,,
            Work,2024-05-01,2024-05-01T10:00:00,,
            Work,2024-05-01T09:00:00,,,
            Work,2024-02-30T09:00:00,2024-05-01T25:00:00,,
            Work,2024-05-01T10:00:00,2024-05-01T09:59:59,,
            Work,2024-05-01T09:00:00
            Work,2024-05-01T09:00:61,2024-05-01T10:00:00x,,

            """
        #expect(issues(text) == [
            .init(line: 3, kind: .emptyTypeName),
            .init(line: 4, kind: .badTime(column: "start", value: "2024-05-01")),
            .init(line: 5, kind: .badTime(column: "finish", value: "")),
            .init(line: 6, kind: .badTime(column: "start", value: "2024-02-30T09:00:00")),
            .init(line: 6, kind: .badTime(column: "finish", value: "2024-05-01T25:00:00")),
            .init(line: 7, kind: .finishBeforeStart),
            .init(line: 8, kind: .missingColumns(found: 2, expected: 3)),
            .init(line: 9, kind: .badTime(column: "start", value: "2024-05-01T09:00:61")),
            .init(line: 9, kind: .badTime(column: "finish", value: "2024-05-01T10:00:00x")),
        ])
        #expect(ATimeLoggerImportError(issues: [.init(line: 7, kind: .finishBeforeStart)]).description
                == "Line 7: finish is before start")
        // What an entry still running when the file was written would look like.
        #expect(ATimeLoggerImportError(issues: [.init(line: 5, kind: .badTime(column: "finish", value: ""))]).description
                == "Line 5: no finish time")
        #expect(ATimeLoggerImportError(issues: [.init(line: 4, kind: .badTime(column: "start", value: "2024-05-01"))]).description
                == "Line 4: invalid start time \"2024-05-01\"")
        #expect(ATimeLoggerImportError(issues: [.init(line: 8, kind: .missingColumns(found: 2, expected: 3))]).description
                == "Line 8: 2 columns, expected at least 3")
    }

    @Test func aFileWithOnlyAHeaderHasNoEntries() {
        #expect(issues("type,start,finish,comment,tags\r\n") == [.init(line: 2, kind: .noEntries)])
    }

    @Test func otherHeadersAreStillRefused() {
        #expect(issues("type,start,end\nWork,2024-05-01T09:00:00,2024-05-01T10:00:00\n") == [.init(line: 1, kind: .wrongHeader)])
        #expect(detectImportFileKind(Data("type,start,end\n".utf8)) == .unknown)
        #expect(detectImportFileKind(Data("type,start\n".utf8)) == .unknown)
        #expect(detectImportFileKind(ATimeLoggerFixture.timedExport([])) == .aTimeLogger)
    }

    // MARK: In the store

    @Test func importedEntriesAreExactNotApproximate() async throws {
        let store = try Store(location: .inMemory)
        let imp = try parse(sample, calendar: utc)
        let batch = try await store.applyATimeLoggerImport(imp, parents: ["Coding @ Work": "Work"], at: t(0))

        #expect(batch.entryCount == 4)
        let entries = try await store.allEntries().sorted { $0.start < $1.start }
        #expect(entries.map(\.start) == imp.entries.map(\.start))
        #expect(entries.map(\.end) == imp.entries.map(\.end))
        #expect(entries.map(\.comment) == ["", "", "parser", ""])
        #expect(entries.allSatisfy { !$0.approximate })
        #expect(entries.allSatisfy { $0.importBatchID == batch.id })
        let types = try await store.allTypes()
        let work = try #require(types.first { $0.name == "Work" })
        #expect(types.first { $0.name == "Coding @ Work" }?.parentID == work.id)

        // The same file again is refused, and undoing removes everything it added.
        await #expect(throws: StoreError.fileAlreadyImported(batch)) {
            try await store.applyATimeLoggerImport(imp, parents: [:], at: t(10))
        }
        try await store.undoImport(batchID: batch.id)
        #expect(try await store.allEntries().isEmpty)
        #expect(try await store.allTypes().isEmpty)
    }

    @Test func entriesLaidOutFromDatesAreStillMarkedApproximate() async throws {
        let store = try Store(location: .inMemory)
        let dated = try ATimeLoggerImporter.parse(ATimeLoggerFixture.export([
            .init(type: "Work", seconds: 3600, from: "2024-03-04", to: "2024-03-04"),
        ]), fileName: "export.csv", calendar: utc)
        #expect(!dated.hasClockTimes)
        _ = try await store.applyATimeLoggerImport(dated, parents: [:], at: t(0))
        #expect(try await store.allEntries().allSatisfy(\.approximate))
    }
}
