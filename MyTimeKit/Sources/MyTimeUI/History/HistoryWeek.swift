import Foundation
import MyTimeCore

/// Week arithmetic and the text History shows for weeks, days and clock times. Pure, so it can be
/// tested with a fixed calendar and locale.
struct HistoryWeek {
    let calendar: Calendar
    let locale: Locale

    init(calendar: Calendar, locale: Locale? = nil) {
        self.calendar = calendar
        self.locale = locale ?? calendar.locale ?? .current
    }

    // MARK: Week maths

    /// The calendar week containing `date`; the first weekday comes from the calendar.
    func week(containing date: Date) -> DateInterval {
        calendar.dateInterval(of: .weekOfYear, for: date) ?? DateInterval(start: calendar.startOfDay(for: date), duration: 7 * 86_400)
    }

    /// The week `offset` weeks away from `week`.
    func week(_ offset: Int, from week: DateInterval) -> DateInterval {
        let moved = calendar.date(byAdding: .weekOfYear, value: offset, to: week.start) ?? week.start.addingTimeInterval(Double(offset) * 7 * 86_400)
        return self.week(containing: moved)
    }

    func isCurrent(_ week: DateInterval, now: Date) -> Bool {
        self.week(containing: now) == week
    }

    /// What to store in `Navigation.historyDate` to show the week containing `date`: nil for the
    /// current week, so the screen keeps following "this week" as time passes.
    func navigationDate(for date: Date, now: Date) -> Date? {
        let target = week(containing: date)
        return isCurrent(target, now: now) ? nil : target.start
    }

    /// The days of `week`, oldest first. Each is a real calendar day, so a DST change gives 23 or 25 hours.
    func days(in week: DateInterval) -> [DateInterval] {
        var days: [DateInterval] = []
        var probe = week.start
        while probe < week.end, let day = calendar.dateInterval(of: .day, for: probe) {
            if let last = days.last, day.start <= last.start { break }
            days.append(day)
            probe = day.end
        }
        return days
    }

    // MARK: Text

    /// "This week", "Last week", or the range: "Nov 10 – 16, 2024", "Nov 29 – Dec 5",
    /// "Dec 29, 2025 – Jan 4, 2026". The year is left out when it is the current one.
    func label(for week: DateInterval, now: Date) -> String {
        let current = self.week(containing: now)
        if week == current { return "This week" }
        if week == self.week(-1, from: current) { return "Last week" }

        let first = week.start
        let last = calendar.date(byAdding: .day, value: -1, to: week.end).map { calendar.startOfDay(for: $0) } ?? first
        let thisYear = calendar.component(.year, from: now)
        let firstYear = calendar.component(.year, from: first)
        let lastYear = calendar.component(.year, from: last)
        let monthDay = style.month(.abbreviated).day()

        if firstYear != lastYear {
            let withYear = monthDay.year()
            return "\(first.formatted(withYear)) – \(last.formatted(withYear))"
        }
        let sameMonth = calendar.component(.month, from: first) == calendar.component(.month, from: last)
        let end = sameMonth ? last.formatted(style.day()) : last.formatted(monthDay)
        let range = "\(first.formatted(monthDay)) – \(end)"
        return firstYear == thisYear ? range : "\(range), \(firstYear)"
    }

    /// "Today, Sunday, December 6", "Friday, December 4", or with the year when it is not the
    /// current one: "Wednesday, November 13, 2024".
    func heading(for day: Date, now: Date) -> String {
        let sameYear = calendar.component(.year, from: day) == calendar.component(.year, from: now)
        let base = style.weekday(.wide).month(.wide).day()
        let text = day.formatted(sameYear ? base : base.year())
        return calendar.isDate(day, inSameDayAs: now) ? "Today, \(text)" : text
    }

    /// "2:32 PM", or "about 2:32 PM" for a reconstructed time.
    func time(_ date: Date, approximate: Bool = false) -> String {
        let text = date.formatted(style.hour().minute())
        return approximate ? "about \(text)" : text
    }

    /// The end column: the clock time, with "+1" (or "+2" …) when the entry ends on a later day than it starts.
    func endTime(_ end: Date, start: Date, approximate: Bool) -> String {
        let text = time(end, approximate: approximate)
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: start), to: calendar.startOfDay(for: end)).day ?? 0
        return days > 0 ? "\(text) +\(days)" : text
    }

    private var style: Date.FormatStyle {
        Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
    }
}
