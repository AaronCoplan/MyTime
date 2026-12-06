import Foundation
import Testing
@testable import MyTimeCore

@Suite struct TotalsPerformanceTests {
    /// The brief's target is well under 100 ms in a release build. Tests run in debug, so the bound
    /// here is deliberately loose: it catches an accidental entries-times-days algorithm, not drift.
    @Test func byDayOverTenThousandEntriesAndTwoThousandDays() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        let start = calendar.date(from: DateComponents(year: 2019, month: 1, day: 1))!
        let end = calendar.date(byAdding: .day, value: 2000, to: start)!
        let range = DateInterval(start: start, end: end)

        let work = ActivityType(name: "Work", colorHex: "#2456C2")
        let home = ActivityType(name: "In House", colorHex: "#0F8F84")
        let types = [
            work, home,
            ActivityType(name: "Sleep", colorHex: "#4A5568"),
            ActivityType(name: "Coding @ Work", parentID: work.id, colorHex: "#E8892A"),
            ActivityType(name: "Meeting @ Work", parentID: work.id, colorHex: "#7A4FC4"),
            ActivityType(name: "Cooking", parentID: home.id, colorHex: "#B8336A"),
        ]
        var random = TotalsTestRandom(seed: 2019)
        let entries = totalsRandomEntries(count: 10_000, types: types,
                                          from: Int(start.timeIntervalSince1970), to: Int(end.timeIntervalSince1970),
                                          using: &random)
        let now = end

        let clock = ContinuousClock()
        var days: [DaySummary] = []
        let elapsed = clock.measure {
            days = Totals.byDay(entries: entries, types: types, in: range, calendar: calendar, now: now)
        }

        #expect(days.count == 2000)
        #expect(elapsed < .seconds(2), "byDay took \(elapsed)")

        let whole = Totals.summary(entries: entries, types: types, in: range, now: now)
        #expect(days.reduce(0) { $0 + $1.summary.trackedSeconds } == whole.trackedSeconds)
        for type in types {
            #expect(days.reduce(0) { $0 + ($1.summary.rollupSeconds[type.id] ?? 0) } == whole.rollupSeconds[type.id] ?? 0)
            #expect(days.reduce(0) { $0 + ($1.summary.exclusiveSeconds[type.id] ?? 0) } == whole.exclusiveSeconds[type.id] ?? 0)
        }
    }
}
