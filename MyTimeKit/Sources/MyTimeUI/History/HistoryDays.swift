import Foundation
import MyTimeCore

/// One day section of the History screen.
struct HistoryDay: Identifiable, Equatable {
    var interval: DateInterval
    var isToday: Bool
    /// Entries that start this day, newest first. An entry crossing midnight is listed only on the
    /// day it starts, though its time counts towards every day it touches.
    var rows: [Entry]
    var hasApproximate: Bool

    var id: Date { interval.start }
}

/// The type filter: nothing, or one type together with its children (a parent's time includes theirs).
struct HistoryFilter: Equatable {
    var typeID: UUID?

    func includes(_ type: ActivityType) -> Bool {
        guard let typeID else { return true }
        return type.id == typeID || type.parentID == typeID
    }

    func includes(_ entry: Entry, types: [UUID: ActivityType]) -> Bool {
        guard let typeID else { return true }
        if entry.typeID == typeID { return true }
        return types[entry.typeID]?.parentID == typeID
    }
}

enum HistoryGrouping {
    /// Day sections for `week`, newest first: every day with time or entries passing the filter,
    /// plus today when it falls in the week. Empty when nothing in the week passes the filter.
    static func days(entries: [Entry], types: [ActivityType], filter: HistoryFilter, week: DateInterval,
                     calendar: Calendar, now: Date) -> [HistoryDay] {
        let byID = Dictionary(types.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let visible = entries.filter { filter.includes($0, types: byID) }
        let weekDays = HistoryWeek(calendar: calendar).days(in: week)

        var sections: [HistoryDay] = []
        var anyContent = false
        for day in weekDays {
            let rows = visible
                .filter { day.contains($0.start) && $0.start < day.end }
                .sorted { $0.start != $1.start ? $0.start > $1.start : $0.id.uuidString < $1.id.uuidString }
            let hasTime = visible.contains { entry in
                let span = entry.interval(now: now)
                return span.start < day.end && span.end > day.start
            }
            let isToday = day.contains(now) && now < day.end
            anyContent = anyContent || !rows.isEmpty || hasTime
            guard !rows.isEmpty || hasTime || isToday else { continue }
            sections.append(HistoryDay(interval: day, isToday: isToday, rows: rows,
                                       hasApproximate: rows.contains(where: \.approximate)))
        }
        // An empty week shows its own empty state rather than a lone, empty "Today".
        return anyContent ? sections.reversed() : []
    }

    /// The day's timeline (lanes only for types with time that day and passing the filter) and the
    /// figure for "<total> tracked": everything tracked, or the filtered type's rolled-up time.
    static func timeline(for day: DateInterval, entries: [Entry], types: [ActivityType], filter: HistoryFilter,
                         calendar: Calendar, now: Date) -> (content: DayTimeline.Content, totalSeconds: Int) {
        // All types, so a parent's figure includes its children's time.
        let summary = Totals.summary(entries: entries, types: types, in: day, now: now)
        let laneTypes = types.orderedForDisplay(includeArchived: true).filter {
            filter.includes($0) && (summary.rollupSeconds[$0.id] ?? 0) > 0
        }
        let content = DayTimeline.Content.make(day: day, entries: entries, types: laneTypes, allTypes: types,
                                               calendar: calendar, now: now)
        let total = filter.typeID.map { summary.rollupSeconds[$0] ?? 0 } ?? summary.trackedSeconds
        return (content, total)
    }

    /// Where "Go to latest entries" goes: the start of the most recent entry before the week, or
    /// failing that the earliest one after it. `candidates` may be in any order.
    static func latestEntryDate(outside week: DateInterval, candidates: [Entry]) -> Date? {
        if let before = candidates.filter({ $0.start < week.start }).map(\.start).max() { return before }
        return candidates.filter { $0.start >= week.end }.map(\.start).min()
    }
}
