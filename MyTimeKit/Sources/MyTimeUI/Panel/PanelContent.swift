import Foundation
import MyTimeCore

/// Everything the panel shows, worked out from the model's state without a view so it can be
/// tested. Values that change every second take `now` rather than being stored.
struct PanelContent: Equatable {
    struct Row: Identifiable, Equatable {
        var id: UUID
        var name: String
        var colorHex: String
        var isChild: Bool
        /// When the running session started; nil while stopped.
        var runningSince: Date?
        /// "since 9:02 AM" while running, "click to start" otherwise.
        var subtitle: String
        /// "9:02 AM", kept for the accessibility label.
        var sinceTime: String?

        var isRunning: Bool { runningSince != nil }

        /// Leading padding of the row; children sit under their parent's name.
        var leadingInset: Double { isChild ? 36 : 14 }

        func sessionSeconds(now: Date) -> Int {
            guard let runningSince else { return 0 }
            return max(0, Int(now.wholeSeconds.timeIntervalSince(runningSince.wholeSeconds)))
        }

        /// "6:12:40" while running, nil while stopped.
        func sessionText(now: Date) -> String? {
            isRunning ? DurationFormat.clock(sessionSeconds(now: now)) : nil
        }

        /// "Work, running since 9:02 AM, 6 hours, 12 minutes" or "In House, not running".
        func accessibilityLabel(now: Date, locale: Locale) -> String {
            guard isRunning, let sinceTime else { return "\(name), not running" }
            return "\(name), running since \(sinceTime), \(PanelContent.spokenDuration(sessionSeconds(now: now), locale: locale))"
        }
    }

    var rows: [Row]
    var runningCount: Int

    /// No types to show: the panel offers to add one instead.
    var isEmpty: Bool { rows.isEmpty }

    /// "2 running", or nil when nothing runs (the header is then left out).
    var runningLabel: String? { runningCount > 0 ? "\(runningCount) running" : nil }

    /// The number keys reach the first nine types.
    var keyHint: String? {
        switch min(rows.count, 9) {
        case 0: nil
        case 1: "key 1 toggles a type"
        case let n: "keys 1–\(n) toggle a type"
        }
    }

    /// `types` must already be in display order (`AppModel.displayTypes`).
    static func make(types: [ActivityType], running: [Entry], locale: Locale = .autoupdatingCurrent,
                     calendar: Calendar = .autoupdatingCurrent) -> PanelContent {
        let style = Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, calendar: calendar,
                                     timeZone: calendar.timeZone)
        let starts = Dictionary(running.map { ($0.typeID, $0.start) }, uniquingKeysWith: min)
        let rows = types.map { type in
            let since = starts[type.id]
            let sinceTime = since.map { $0.formatted(style) }
            return Row(id: type.id, name: type.name, colorHex: type.colorHex, isChild: type.parentID != nil,
                       runningSince: since, subtitle: sinceTime.map { "since \($0)" } ?? "click to start",
                       sinceTime: sinceTime)
        }
        return PanelContent(rows: rows, runningCount: rows.count { $0.isRunning })
    }

    // MARK: Today

    /// "6h 12m", or "0m" before anything has been tracked (where a lane would show "—").
    static func trackedText(_ seconds: Int) -> String {
        seconds < 60 ? "0m" : DurationFormat.hoursMinutes(seconds)
    }

    /// Above this many types the list scrolls and the Today timeline keeps only types with time today.
    static let compactThreshold = 8

    /// Types that get a lane in the Today timeline. A short list shows every type, as the design
    /// does; a long one would push the panel off the screen, so idle types drop out of it, and on a
    /// busy day only the `compactThreshold` types with the most time stay (in display order).
    static func timelineTypes(_ types: [ActivityType], summary: TimeSummary, running: [Entry]) -> [ActivityType] {
        guard types.count > compactThreshold else { return types }
        let runningIDs = Set(running.map(\.typeID))
        let active = types.enumerated().filter { _, type in
            (summary.rollupSeconds[type.id] ?? 0) > 0 || runningIDs.contains(type.id)
        }
        guard active.count > compactThreshold else { return active.map(\.element) }
        let busiest = active
            .sorted { a, b in
                let (timeA, timeB) = (summary.rollupSeconds[a.element.id] ?? 0, summary.rollupSeconds[b.element.id] ?? 0)
                return timeA != timeB ? timeA > timeB : a.offset < b.offset
            }
            .prefix(compactThreshold)
        return busiest.sorted { $0.offset < $1.offset }.map(\.element)
    }

    // MARK: Layout

    static let rowHeight: Double = 54

    /// Height of the scrolling type list, or nil when every row fits and the list sizes itself.
    /// Half a row peeks out at the bottom so it is plain there is more.
    static func listHeight(rowCount: Int) -> Double? {
        guard rowCount > compactThreshold else { return nil }
        return (Double(compactThreshold) + 0.5) * rowHeight
    }

    // MARK: Accessibility

    /// "6 hours, 12 minutes"; seconds only under a minute, so a fresh timer is not read as zero.
    static func spokenDuration(_ seconds: Int, locale: Locale) -> String {
        let seconds = max(0, seconds)
        if seconds < 60 {
            return Duration.seconds(seconds).formatted(.units(allowed: [.seconds], width: .wide).locale(locale))
        }
        // Whole minutes, so the label never claims a minute that has not passed.
        return Duration.seconds(seconds / 60 * 60)
            .formatted(.units(allowed: [.hours, .minutes], width: .wide).locale(locale))
    }
}
