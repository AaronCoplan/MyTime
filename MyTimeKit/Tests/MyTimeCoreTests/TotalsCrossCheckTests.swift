import Foundation
import Testing
@testable import MyTimeCore

/// Every total checked against a second-by-second count, across both daylight saving changes,
/// with running, zero-length and overlapping entries, partial-day ranges and a type that is not
/// in `types`.
@Suite struct TotalsCrossCheckTests {
    @Test(arguments: [DateComponents(year: 2024, month: 3, day: 8), DateComponents(year: 2024, month: 11, day: 1)])
    func byDayMatchesASecondBySecondCount(firstDay: DateComponents) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        let base = Int(calendar.date(from: firstDay)!.timeIntervalSince1970)
        let span = 4 * 86_400
        let parent = ActivityType(name: "P", colorHex: "#000000")
        let child1 = ActivityType(name: "C1", parentID: parent.id, colorHex: "#000000")
        let child2 = ActivityType(name: "C2", parentID: parent.id, colorHex: "#000000")
        let typeIDs = [parent.id, child1.id, child2.id, UUID()]   // the last is not in `types`
        let types = [parent, child1, child2]
        var rng = SplitMix64(seed: UInt64(base))

        for _ in 0..<6 {
            let origin = base - 7_200
            let size = span + 20_000
            var covered = Array(repeating: [Bool](repeating: false, count: size), count: typeIDs.count)
            let now = base + Int.random(in: 0...span, using: &rng)
            var entries: [Entry] = []
            for _ in 0..<30 {
                let index = Int.random(in: 0..<typeIDs.count, using: &rng)
                let start = base + Int.random(in: -3_600...span, using: &rng)
                let running = Int.random(in: 0...12, using: &rng) == 0
                let end = running ? now : start + Int.random(in: 0...12_000, using: &rng)
                entries.append(Entry(typeID: typeIDs[index], start: Date(timeIntervalSince1970: TimeInterval(start)),
                                     end: running ? nil : Date(timeIntervalSince1970: TimeInterval(end))))
                if end > start { for s in start..<end { covered[index][s - origin] = true } }
            }
            let rangeStart = base + Int.random(in: 0...7_200, using: &rng)
            let rangeEnd = base + span - Int.random(in: 0...7_200, using: &rng)
            let range = DateInterval(start: Date(timeIntervalSince1970: TimeInterval(rangeStart)),
                                     end: Date(timeIntervalSince1970: TimeInterval(rangeEnd)))
            let nowDate = Date(timeIntervalSince1970: TimeInterval(now))
            let days = Totals.byDay(entries: entries, types: types, in: range, calendar: calendar, now: nowDate)
            #expect(days.count == 4 || days.count == 5)

            for day in days {
                let from = max(Int(day.day.timeIntervalSince1970), rangeStart)
                let to = min(Int(calendar.date(byAdding: .day, value: 1, to: day.day)!.timeIntervalSince1970), rangeEnd)
                var tracked = 0, own = 0, rollup = 0, exclusive = 0
                for s in from..<to {
                    let i = s - origin
                    let p = covered[0][i], c = covered[1][i] || covered[2][i], other = covered[3][i]
                    if p || c || other { tracked += 1 }
                    if p { own += 1 }
                    if p || c { rollup += 1 }
                    if p && !c { exclusive += 1 }
                }
                #expect(day.summary.trackedSeconds == tracked)
                #expect(day.summary.ownSeconds[parent.id, default: 0] == own)
                #expect(day.summary.rollupSeconds[parent.id, default: 0] == rollup)
                #expect(day.summary.exclusiveSeconds[parent.id, default: 0] == exclusive)
            }
            let whole = Totals.summary(entries: entries, types: types, in: range, now: nowDate)
            #expect(whole.trackedSeconds == days.reduce(0) { $0 + $1.summary.trackedSeconds })
        }
    }
}
