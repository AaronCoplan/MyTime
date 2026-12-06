import Foundation
import MyTimeCore

/// The words and numbers the Reports screen shows, kept apart from the view so they can be tested.
enum ReportFormat {
    /// "Sunday, Dec 6, 2026", "Nov 30 to Dec 6, 2026", "December 2026", "2026".
    static func periodTitle(_ range: ReportRange, interval: DateInterval, calendar: Calendar) -> String {
        switch range {
        case .day: return string(interval.start, "EEEEMMMdyyyy", calendar)
        case .week, .all: return dayRange(interval, calendar: calendar)
        case .month: return string(interval.start, "MMMMyyyy", calendar)
        case .year: return string(interval.start, "yyyy", calendar)
        }
    }

    /// "Nov 30 to Dec 6, 2026", or with both years when they differ, or one date for a single day.
    static func dayRange(_ interval: DateInterval, calendar: Calendar) -> String {
        let first = interval.start
        let last = calendar.startOfDay(for: max(first, interval.end.addingTimeInterval(-1)))
        if calendar.isDate(first, inSameDayAs: last) { return string(first, "MMMdyyyy", calendar) }
        if calendar.component(.year, from: first) == calendar.component(.year, from: last) {
            return "\(string(first, "MMMd", calendar)) to \(string(last, "MMMdyyyy", calendar))"
        }
        return "\(string(first, "MMMdyyyy", calendar)) to \(string(last, "MMMdyyyy", calendar))"
    }

    static func trackedDays(_ count: Int) -> String {
        switch count {
        case 0: "No days with tracked time"
        case 1: "1 day with tracked time"
        default: "\(count) days with tracked time"
        }
    }

    /// "57%", "<1%" for a sliver, ">99%" for nearly all, and "" when there is nothing to divide by.
    static func percent(_ part: Int, of whole: Int) -> String {
        guard whole > 0 else { return "" }
        let value = Int((Double(part) * 100 / Double(whole)).rounded())
        if value == 0 && part > 0 { return "<1%" }
        // Rounding must not claim the whole when part of it is missing.
        if value == 100 && part < whole { return ">99%" }
        return "\(value)%"
    }

    /// "longest: Wed, 8h 24m". The day is named as precisely as the range needs.
    static func longestDay(_ day: Date, seconds: Int, range: ReportRange, calendar: Calendar) -> String {
        let template = switch range {
        case .day, .week: "EEE"
        case .month, .year: "MMMd"
        case .all: "MMMdyyyy"
        }
        return "longest: \(string(day, template, calendar)), \(DurationFormat.hoursMinutes(seconds))"
    }

    /// The name under one bar of the chart: "Mon", "14", "Mar", "Mar 2025".
    static func bucketLabel(_ start: Date, range: ReportRange, calendar: Calendar) -> String {
        let template = switch range {
        case .day, .week: "EEE"
        case .month: "d"
        case .year: "MMM"
        case .all: "MMMyyyy"
        }
        return string(start, template, calendar)
    }

    /// The total under one bar. A month of days leaves too little room for "8h 06m", so it gets "8:06".
    static func bucketTotal(_ seconds: Int, range: ReportRange) -> String {
        guard range == .month else { return DurationFormat.hoursMinutes(seconds) }
        return seconds >= 60 ? DurationFormat.menuBar(seconds) : "—"
    }

    /// A child's name without a trailing " @ Parent", which only repeats what the tile already says.
    static func shortChildName(_ child: String, parent: String) -> String {
        let suffix = " @ \(parent)"
        guard child.count > suffix.count, child.lowercased().hasSuffix(suffix.lowercased()) else { return child }
        return String(child.dropLast(suffix.count))
    }

    static func shareTitle(child: String, parent: String) -> String {
        "\(shortChildName(child, parent: parent)) share of \(parent)"
    }

    /// "25h 18m of 44h 42m".
    static func shareDetail(child: Int, parent: Int) -> String {
        "\(DurationFormat.hoursMinutes(child)) of \(DurationFormat.hoursMinutes(parent))"
    }

    /// "MyTime 2026-11-30 to 2026-12-06.csv", or one date for a single day.
    static func exportFileName(_ interval: DateInterval, calendar: Calendar) -> String {
        // File names use Gregorian dates whatever calendar the user reads in.
        var posix = Calendar(identifier: .gregorian)
        posix.timeZone = calendar.timeZone
        posix.locale = Locale(identifier: "en_US_POSIX")
        let first = interval.start
        let last = calendar.startOfDay(for: max(first, interval.end.addingTimeInterval(-1)))
        let start = fixed(first, posix)
        if calendar.isDate(first, inSameDayAs: last) { return "MyTime \(start).csv" }
        return "MyTime \(start) to \(fixed(last, posix)).csv"
    }

    /// Axis labels for the hours scale: "0", "30m", "6h", "7.5h".
    static func axisHours(_ hours: Double) -> String {
        if hours <= 0 { return "0" }
        if hours < 1 { return "\(Int((hours * 60).rounded()))m" }
        if hours == hours.rounded() { return "\(Int(hours))h" }
        return "\(hours.formatted(.number.precision(.fractionLength(0...1))))h"
    }

    // MARK: Helpers

    private static func string(_ date: Date, _ template: String, _ calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = calendar.locale ?? .current
        formatter.setLocalizedDateFormatFromTemplate(template)
        return formatter.string(from: date)
    }

    private static func fixed(_ date: Date, _ calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = calendar.locale
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }
}
