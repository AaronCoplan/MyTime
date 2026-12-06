import Foundation
import MyTimeCore

/// Text for the Settings window that depends on dates, paths and counts.
struct SettingsFormat {
    var calendar: Calendar
    var locale: Locale = .autoupdatingCurrent

    /// "today, 3:14 PM", "yesterday, 9:02 AM", "Dec 4, 9:02 AM", or with the year when it is not this year's.
    func moment(_ date: Date, now: Date) -> String {
        let time = date.formatted(style(date: .omitted, time: .shortened))
        if calendar.isDate(date, inSameDayAs: now) { return "today, \(time)" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return "yesterday, \(time)"
        }
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        let day = sameYear ? style().month(.abbreviated).day() : style().month(.abbreviated).day().year()
        return "\(date.formatted(day)), \(time)"
    }

    /// "Dec 6, 2026"
    func day(_ date: Date) -> String {
        date.formatted(style().month(.abbreviated).day().year())
    }

    func count(_ value: Int) -> String {
        value.formatted(.number.locale(locale))
    }

    /// "Dec 6, 2026 · 2,468 entries · report.csv"
    func batchSummary(_ batch: ImportBatch) -> String {
        let entries = batch.entryCount == 1 ? "1 entry" : "\(count(batch.entryCount)) entries"
        return [day(batch.importedAt), entries, batch.fileName].joined(separator: " · ")
    }

    private func style(date: Date.FormatStyle.DateStyle? = nil, time: Date.FormatStyle.TimeStyle? = nil) -> Date.FormatStyle {
        Date.FormatStyle(date: date, time: time, locale: locale, calendar: calendar, timeZone: calendar.timeZone)
    }

    /// The path with the user's home folder shortened to "~".
    static func displayPath(_ path: String, home: String = realHomeDirectory) -> String {
        let home = home.hasSuffix("/") ? String(home.dropLast()) : home
        guard !home.isEmpty else { return path }
        if path == home { return "~" }
        if path.hasPrefix(home + "/") { return "~" + path.dropFirst(home.count) }
        return path
    }

    /// The user's home folder. Inside the sandbox `NSHomeDirectory()` is the app's container, which
    /// is not where the folders the user picks live.
    static var realHomeDirectory: String {
        guard let entry = getpwuid(getuid()), let directory = entry.pointee.pw_dir else { return NSHomeDirectory() }
        return String(cString: directory)
    }
}
