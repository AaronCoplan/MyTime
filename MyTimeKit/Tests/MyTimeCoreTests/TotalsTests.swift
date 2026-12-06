import Foundation
import Testing
@testable import MyTimeCore

private let hour = 3600
private let minute = 60

private func at(_ seconds: Int) -> Date { Date(timeIntervalSince1970: TimeInterval(seconds)) }

private func range(_ a: Int, _ b: Int) -> DateInterval { DateInterval(start: at(a), end: at(b)) }

private func entry(_ type: ActivityType, _ start: Int, _ end: Int?) -> Entry {
    Entry(typeID: type.id, start: at(start), end: end.map(at))
}

private func calendar(_ identifier: String) -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: identifier)!
    return calendar
}

/// A wall-clock instant in `calendar`'s zone, as unix seconds.
private func local(_ calendar: Calendar, _ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Int {
    let date = calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    return Int(date.timeIntervalSince1970)
}

/// Adds up every day's figures, key by key.
private func sum(_ days: [DaySummary]) -> TimeSummary {
    days.reduce(into: TimeSummary()) { total, day in
        total.trackedSeconds += day.summary.trackedSeconds
        total.ownSeconds.merge(day.summary.ownSeconds, uniquingKeysWith: +)
        total.rollupSeconds.merge(day.summary.rollupSeconds, uniquingKeysWith: +)
        total.exclusiveSeconds.merge(day.summary.exclusiveSeconds, uniquingKeysWith: +)
    }
}

@Suite struct TotalsTests {
    let work = ActivityType(name: "Work", colorHex: "#2456C2")
    let home = ActivityType(name: "In House", colorHex: "#0F8F84")
    var coding: ActivityType { ActivityType(id: codingID, name: "Coding @ Work", parentID: work.id, colorHex: "#E8892A") }
    var meeting: ActivityType { ActivityType(id: meetingID, name: "Meeting @ Work", parentID: work.id, colorHex: "#7A4FC4") }
    let codingID = UUID()
    let meetingID = UUID()
    var types: [ActivityType] { [work, home, coding, meeting] }

    // MARK: summary

    @Test func emptyInputGivesAnEmptySummary() {
        #expect(Totals.summary(entries: [], types: types, in: range(0, 10 * hour), now: at(0)) == TimeSummary())
    }

    @Test func parentWithTwoOverlappingChildren() {
        // Work 9:00-12:00; Coding 10:00-11:30 and Meeting 11:00-13:00 overlap each other and run past Work.
        let entries = [
            entry(work, 9 * hour, 12 * hour),
            entry(coding, 10 * hour, 11 * hour + 30 * minute),
            entry(meeting, 11 * hour, 13 * hour),
        ]
        let s = Totals.summary(entries: entries, types: types, in: range(0, 24 * hour), now: at(24 * hour))

        #expect(s.ownSeconds[work.id] == 3 * hour)
        #expect(s.ownSeconds[codingID] == 90 * minute)
        #expect(s.ownSeconds[meetingID] == 2 * hour)
        // 9:00-13:00, counted once even where Work, Coding and Meeting all run.
        #expect(s.rollupSeconds[work.id] == 4 * hour)
        #expect(s.rollupSeconds[codingID] == 90 * minute)
        #expect(s.rollupSeconds[meetingID] == 2 * hour)
        // Only 9:00-10:00 is Work with no child.
        #expect(s.exclusiveSeconds[work.id] == 1 * hour)
        #expect(s.exclusiveSeconds[codingID] == nil)
        #expect(s.trackedSeconds == 4 * hour)
    }

    @Test func nothingElseTimeIsWhatNoChildCovers() {
        // Work all day with child time in two separate gaps: 8h - (1h + 2h) = 5h alone.
        let entries = [
            entry(work, 9 * hour, 17 * hour),
            entry(coding, 10 * hour, 11 * hour),
            entry(meeting, 14 * hour, 16 * hour),
            entry(home, 18 * hour, 20 * hour),
        ]
        let s = Totals.summary(entries: entries, types: types, in: range(0, 24 * hour), now: at(24 * hour))
        #expect(s.exclusiveSeconds[work.id] == 5 * hour)
        #expect(s.rollupSeconds[work.id] == 8 * hour)
        // A top-level type with no children is not a parent and gets no "nothing else" figure.
        #expect(s.exclusiveSeconds[home.id] == nil)
        #expect(s.rollupSeconds[home.id] == 2 * hour)
        #expect(s.trackedSeconds == 10 * hour)
    }

    @Test func parentWithOnlyChildTimeHasRollupButNoOwnOrExclusive() {
        let entries = [entry(coding, 10 * hour, 11 * hour)]
        let s = Totals.summary(entries: entries, types: types, in: range(0, 24 * hour), now: at(24 * hour))
        #expect(s.ownSeconds[work.id] == nil)
        #expect(s.rollupSeconds[work.id] == hour)
        #expect(s.exclusiveSeconds[work.id] == nil)
    }

    @Test func parentWithNoChildTimeIsAllExclusive() {
        let entries = [entry(work, 10 * hour, 11 * hour)]
        let s = Totals.summary(entries: entries, types: types, in: range(0, 24 * hour), now: at(24 * hour))
        #expect(s.rollupSeconds[work.id] == hour)
        #expect(s.exclusiveSeconds[work.id] == hour)
    }

    @Test func overlappingEntriesOfOneTypeCountOnce() {
        let entries = [entry(home, 0, 2 * hour), entry(home, hour, 3 * hour)]
        let s = Totals.summary(entries: entries, types: types, in: range(0, 24 * hour), now: at(24 * hour))
        #expect(s.ownSeconds[home.id] == 3 * hour)
        #expect(s.trackedSeconds == 3 * hour)
    }

    @Test func runningEntryCountsUpToNow() {
        let entries = [entry(work, 9 * hour, nil), entry(coding, 10 * hour, nil)]
        // A fractional `now` is rounded down.
        let now = Date(timeIntervalSince1970: TimeInterval(10 * hour + 30 * minute) + 0.75)
        let s = Totals.summary(entries: entries, types: types, in: range(0, 24 * hour), now: now)
        #expect(s.ownSeconds[work.id] == 90 * minute)
        #expect(s.ownSeconds[codingID] == 30 * minute)
        #expect(s.rollupSeconds[work.id] == 90 * minute)
        #expect(s.exclusiveSeconds[work.id] == hour)
        #expect(s.trackedSeconds == 90 * minute)
    }

    @Test func runningEntryStartedAfterNowCountsNothing() {
        let s = Totals.summary(entries: [entry(work, 10 * hour, nil)], types: types,
                               in: range(0, 24 * hour), now: at(9 * hour))
        #expect(s == TimeSummary())
    }

    @Test func entriesAreClippedToTheRange() {
        let entries = [entry(home, 0, 10 * hour), entry(work, 20 * hour, 30 * hour), entry(work, 40 * hour, 50 * hour)]
        let s = Totals.summary(entries: entries, types: types, in: range(5 * hour, 25 * hour), now: at(100 * hour))
        #expect(s.ownSeconds[home.id] == 5 * hour)
        #expect(s.ownSeconds[work.id] == 5 * hour)
        #expect(s.trackedSeconds == 10 * hour)
    }

    @Test func typesMissingFromTheListStillCountAsOwnAndTracked() {
        let stranger = UUID()
        let entries = [Entry(typeID: stranger, start: at(0), end: at(hour)), entry(home, 30 * minute, 2 * hour)]
        let s = Totals.summary(entries: entries, types: types, in: range(0, 24 * hour), now: at(24 * hour))
        #expect(s.ownSeconds[stranger] == hour)
        #expect(s.rollupSeconds[stranger] == hour)
        #expect(s.trackedSeconds == 2 * hour)
    }

    // MARK: segments

    @Test func segmentsAreTheMergedClippedSpansOfOneType() {
        let entries = [
            entry(work, 0, 2 * hour),
            entry(work, hour, 3 * hour),
            entry(work, 5 * hour, nil),
            entry(home, 0, 10 * hour),
        ]
        let lanes = Totals.segments(entries: entries, typeID: work.id, in: range(30 * minute, 24 * hour), now: at(6 * hour))
        #expect(lanes == [range(30 * minute, 3 * hour), range(5 * hour, 6 * hour)])
    }

    // MARK: byDay

    @Test func byDayIncludesEmptyDays() {
        let utc = calendar("UTC")
        let start = local(utc, 2026, 3, 1)
        let entries = [entry(home, start + 2 * 24 * hour + 9 * hour, start + 2 * 24 * hour + 10 * hour)]
        let days = Totals.byDay(entries: entries, types: types, in: range(start, start + 5 * 24 * hour),
                                calendar: utc, now: at(start + 10 * 24 * hour))
        #expect(days.map(\.day) == (0..<5).map { at(start + $0 * 24 * hour) })
        #expect(days.map(\.summary.trackedSeconds) == [0, 0, hour, 0, 0])
        #expect(days[0].summary == TimeSummary())
        #expect(days.map(\.id) == days.map(\.day))
    }

    @Test func byDayOfAnEmptyRangeIsEmpty() {
        #expect(Totals.byDay(entries: [], types: types, in: range(100, 100), calendar: calendar("UTC"), now: at(0)) == [])
    }

    @Test func byDayUsesWholeDaysAtTheEdgesOfAPartialRange() {
        let utc = calendar("UTC")
        let start = local(utc, 2026, 3, 1)
        // Range 12:00 on the 1st to 12:00 on the 2nd touches two calendar days.
        let entries = [entry(home, start, start + 2 * 24 * hour)]
        let days = Totals.byDay(entries: entries, types: types, in: range(start + 12 * hour, start + 36 * hour),
                                calendar: utc, now: at(start + 10 * 24 * hour))
        #expect(days.map(\.day) == [at(start), at(start + 24 * hour)])
        #expect(days.map(\.summary.trackedSeconds) == [12 * hour, 12 * hour])
    }

    @Test func byDayStopsBeforeADayTheRangeOnlyTouches() {
        let utc = calendar("UTC")
        let start = local(utc, 2026, 3, 1)
        let days = Totals.byDay(entries: [], types: types, in: range(start, start + 2 * 24 * hour),
                                calendar: utc, now: at(start))
        #expect(days.count == 2)
    }

    @Test func entrySpanningSeveralDaysAndADaylightSavingChangeSplitsAtLocalMidnight() {
        // New York falls back on Sunday 1 November 2026: that day is 25 hours long.
        let ny = calendar("America/New_York")
        let from = local(ny, 2026, 10, 30, 18)       // Friday 18:00
        let to = local(ny, 2026, 11, 2, 6)           // Monday 06:00
        // 02:30 on the 1st is unambiguous (EST); 01:30 would happen twice.
        let entries = [entry(work, from, to), entry(coding, local(ny, 2026, 10, 31, 23), local(ny, 2026, 11, 1, 2, 30))]
        let rangeStart = local(ny, 2026, 10, 30)
        let rangeEnd = local(ny, 2026, 11, 3)
        let days = Totals.byDay(entries: entries, types: types, in: range(rangeStart, rangeEnd),
                                calendar: ny, now: at(rangeEnd))

        #expect(days.map(\.day) == [local(ny, 2026, 10, 30), local(ny, 2026, 10, 31),
                                    local(ny, 2026, 11, 1), local(ny, 2026, 11, 2)].map(at))
        #expect(days.map(\.summary.trackedSeconds) == [6 * hour, 24 * hour, 25 * hour, 6 * hour])
        // Coding 23:00 to 02:30 lies inside Work: one hour before midnight and 3.5 real hours after,
        // because the clock goes through 01:00-02:00 twice.
        #expect(days.map { $0.summary.ownSeconds[codingID] ?? 0 } == [0, hour, 210 * minute, 0])
        #expect(days.map { $0.summary.exclusiveSeconds[work.id] ?? 0 } == [6 * hour, 23 * hour, 25 * hour - 210 * minute, 6 * hour])

        let whole = Totals.summary(entries: entries, types: types, in: range(rangeStart, rangeEnd), now: at(rangeEnd))
        #expect(whole.trackedSeconds == to - from)
        #expect(sum(days) == whole)
    }

    @Test func springForwardDayIsTwentyThreeHours() {
        // New York springs forward on Sunday 8 March 2026.
        let ny = calendar("America/New_York")
        let rangeStart = local(ny, 2026, 3, 7)
        let rangeEnd = local(ny, 2026, 3, 10)
        let entries = [entry(home, rangeStart, rangeEnd)]
        let days = Totals.byDay(entries: entries, types: types, in: range(rangeStart, rangeEnd), calendar: ny, now: at(rangeEnd))
        #expect(days.map(\.summary.trackedSeconds) == [24 * hour, 23 * hour, 24 * hour])
        #expect(sum(days) == Totals.summary(entries: entries, types: types, in: range(rangeStart, rangeEnd), now: at(rangeEnd)))
    }

    @Test func dayThatStartsAtOneInTheMorningWhereMidnightIsSkipped() {
        // São Paulo began daylight saving at midnight on 4 November 2018, so that day began at 01:00.
        let sp = calendar("America/Sao_Paulo")
        let rangeStart = local(sp, 2018, 11, 3)
        let rangeEnd = local(sp, 2018, 11, 6)
        let entries = [entry(home, rangeStart, rangeEnd)]
        let days = Totals.byDay(entries: entries, types: types, in: range(rangeStart, rangeEnd), calendar: sp, now: at(rangeEnd))
        #expect(days.count == 3)
        #expect(days.map(\.summary.trackedSeconds) == [24 * hour, 23 * hour, 24 * hour])
        #expect(days[1].day == at(local(sp, 2018, 11, 4, 1)))
    }

    @Test func runningEntryInByDayEndsAtNow() {
        let utc = calendar("UTC")
        let start = local(utc, 2026, 3, 1)
        let entries = [entry(work, start + 22 * hour, nil)]
        let days = Totals.byDay(entries: entries, types: types, in: range(start, start + 3 * 24 * hour),
                                calendar: utc, now: at(start + 24 * hour + 3 * hour))
        #expect(days.map(\.summary.trackedSeconds) == [2 * hour, 3 * hour, 0])
    }

    @Test func byDayMatchesSummaryOfEachDayOnRandomData() {
        let ny = calendar("America/New_York")
        let rangeStart = local(ny, 2026, 2, 20)
        let rangeEnd = local(ny, 2026, 11, 10)
        var random = TotalsTestRandom(seed: 7)
        let entries = totalsRandomEntries(count: 600, types: types, from: rangeStart, to: rangeEnd, using: &random)
        let now = at(local(ny, 2026, 6, 1, 12))

        let days = Totals.byDay(entries: entries, types: types, in: range(rangeStart, rangeEnd), calendar: ny, now: now)
        for day in days {
            let interval = ny.dateInterval(of: .day, for: day.day)!
            #expect(day.day == interval.start)
            #expect(day.summary == Totals.summary(entries: entries, types: types, in: interval, now: now))
        }
        #expect(sum(days) == Totals.summary(entries: entries, types: types, in: range(rangeStart, rangeEnd), now: now))
    }
}

/// Deterministic SplitMix64, so failures reproduce.
struct TotalsTestRandom: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// Synthetic entries: mostly minutes to hours long, some crossing midnight, a few multi-day,
/// plus a couple still running.
func totalsRandomEntries(count: Int, types: [ActivityType], from start: Int, to end: Int,
                   using random: inout TotalsTestRandom) -> [Entry] {
    var entries: [Entry] = []
    entries.reserveCapacity(count)
    for index in 0..<count {
        let type = types.randomElement(using: &random)!
        let begin = Int.random(in: start..<end, using: &random)
        let length: Int
        switch Int.random(in: 0..<100, using: &random) {
        case 0..<85: length = Int.random(in: 60...(4 * 3600), using: &random)
        case 85..<98: length = Int.random(in: (4 * 3600)...(20 * 3600), using: &random)
        default: length = Int.random(in: (20 * 3600)...(80 * 3600), using: &random)
        }
        let running = index < 2
        entries.append(Entry(typeID: type.id, start: Date(timeIntervalSince1970: TimeInterval(begin)),
                             end: running ? nil : Date(timeIntervalSince1970: TimeInterval(begin + length))))
    }
    return entries
}
