import Foundation

/// How long a report period is.
public enum ReportRange: String, CaseIterable, Identifiable, Sendable {
    case day, week, month, year, all

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .day: "Day"
        case .week: "Week"
        case .month: "Month"
        case .year: "Year"
        case .all: "All time"
        }
    }

    /// The calendar unit one period spans. All time has none: it runs from the first entry to today.
    var unit: Calendar.Component? {
        switch self {
        case .day: .day
        case .week: .weekOfYear
        case .month: .month
        case .year: .year
        case .all: nil
        }
    }

    /// What one bar of the chart covers. Long ranges go by month so the bars stay readable.
    var bucketUnit: Calendar.Component {
        switch self {
        case .day, .week, .month: .day
        case .year, .all: .month
        }
    }
}

/// One period a report can show: a range and any instant inside it.
public struct ReportPeriod: Hashable, Sendable {
    public var range: ReportRange
    /// Any instant inside the period. Ignored for all time.
    public var anchor: Date

    public init(range: ReportRange, anchor: Date) {
        self.range = range
        self.anchor = anchor
    }

    /// The span the period covers. All time runs from the start of the day of `earliest` (the first
    /// entry, if any) to the end of today.
    func interval(calendar: Calendar, now: Date, earliest: Date?) -> DateInterval {
        guard let unit = range.unit else {
            let today = calendar.dateInterval(of: .day, for: now) ?? DateInterval(start: now, duration: 0)
            let first = earliest.map { calendar.startOfDay(for: min($0, now)) } ?? today.start
            return DateInterval(start: first, end: today.end)
        }
        return calendar.dateInterval(of: unit, for: anchor) ?? DateInterval(start: anchor, duration: 0)
    }

    /// The period `steps` periods later (or earlier, when negative). All time does not move.
    func moved(by steps: Int, calendar: Calendar) -> ReportPeriod {
        guard let unit = range.unit,
              let start = calendar.dateInterval(of: unit, for: anchor)?.start,
              let moved = calendar.date(byAdding: unit, value: steps, to: start)
        else { return self }
        return ReportPeriod(range: range, anchor: moved)
    }

    /// False once the period reaches today, so the report never steps into the future.
    func canMoveForward(calendar: Calendar, now: Date) -> Bool {
        guard range.unit != nil else { return false }
        return interval(calendar: calendar, now: now, earliest: nil).end <= now
    }

    var canMove: Bool { range.unit != nil }
}
