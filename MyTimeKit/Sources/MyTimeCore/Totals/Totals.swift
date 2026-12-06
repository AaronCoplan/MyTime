import Foundation

/// Time totals for one range. Every figure is the length of a union of spans, never a sum of
/// entry durations, because timers run concurrently and children overlap their parent.
///
/// A type with no time in the range has no key; read a missing key as zero.
public struct TimeSummary: Sendable, Hashable {
    /// Union of every entry in range, whatever its type.
    public var trackedSeconds: Int
    /// Union of the type's own entries.
    public var ownSeconds: [UUID: Int]
    /// A parent: union of its own entries and its children's. Any other type: same as own.
    public var rollupSeconds: [UUID: Int]
    /// Parents only: rollup time that no child covers ("Work, nothing else").
    public var exclusiveSeconds: [UUID: Int]

    public init(trackedSeconds: Int = 0, ownSeconds: [UUID: Int] = [:],
                rollupSeconds: [UUID: Int] = [:], exclusiveSeconds: [UUID: Int] = [:]) {
        self.trackedSeconds = trackedSeconds
        self.ownSeconds = ownSeconds
        self.rollupSeconds = rollupSeconds
        self.exclusiveSeconds = exclusiveSeconds
    }
}

public struct DaySummary: Sendable, Hashable, Identifiable {
    /// Start of the calendar day, even when the requested range began later in the day.
    public var day: Date
    public var summary: TimeSummary

    public var id: Date { day }

    public init(day: Date, summary: TimeSummary) {
        self.day = day
        self.summary = summary
    }
}

/// Instants are rounded down to whole seconds before any arithmetic (entries are stored that way
/// already; this mostly affects `now` and the range). Integer arithmetic is what makes the days of
/// `byDay` add up exactly to `summary` over the same range.
public enum Totals {
    public static func summary(entries: [Entry], types: [ActivityType], in range: DateInterval,
                               now: Date) -> TimeSummary {
        let bounds = SecondSpan(start: SecondSpan.seconds(range.start), end: SecondSpan.seconds(range.end))
        let nowSeconds = SecondSpan.seconds(now)
        var spansByType: [UUID: [SecondSpan]] = [:]
        for entry in entries {
            guard let span = clippedSpan(entry, to: bounds, now: nowSeconds) else { continue }
            spansByType[entry.typeID, default: []].append(span)
        }
        return summarize(spansByType, hierarchy: Hierarchy(types))
    }

    /// One element per calendar day that overlaps `range`, oldest first, including empty days.
    /// Days follow `calendar`'s time zone, so they can be 23 or 25 hours long, and an entry that
    /// crosses midnight is split between the days it touches.
    public static func byDay(entries: [Entry], types: [ActivityType], in range: DateInterval,
                             calendar: Calendar, now: Date) -> [DaySummary] {
        let bounds = SecondSpan(start: SecondSpan.seconds(range.start), end: SecondSpan.seconds(range.end))
        guard bounds.length > 0 else { return [] }
        let nowSeconds = SecondSpan.seconds(now)

        let (dayStarts, dayEnds) = days(covering: bounds, calendar: calendar)
        guard !dayEnds.isEmpty else { return [] }

        // Each entry is placed into the days it touches by binary search, so the cost follows the
        // number of entry pieces rather than entries times days.
        var buckets = [[UUID: [SecondSpan]]](repeating: [:], count: dayEnds.count)
        for entry in entries {
            guard var span = clippedSpan(entry, to: bounds, now: nowSeconds) else { continue }
            var day = firstIndex(in: dayEnds, greaterThan: span.start)
            while span.length > 0 && day < dayEnds.count {
                let pieceEnd = min(span.end, dayEnds[day])
                buckets[day][entry.typeID, default: []].append(SecondSpan(start: span.start, end: pieceEnd))
                span.start = pieceEnd
                day += 1
            }
        }

        let hierarchy = Hierarchy(types)
        return dayStarts.indices.map { index in
            let bucket = buckets[index]
            return DaySummary(day: dayStarts[index],
                              summary: bucket.isEmpty ? TimeSummary() : summarize(bucket, hierarchy: hierarchy))
        }
    }

    /// Merged spans of one type's own entries inside `range`, for drawing a timeline lane.
    public static func segments(entries: [Entry], typeID: UUID, in range: DateInterval,
                                now: Date) -> [DateInterval] {
        let bounds = SecondSpan(start: SecondSpan.seconds(range.start), end: SecondSpan.seconds(range.end))
        let nowSeconds = SecondSpan.seconds(now)
        var spans = entries.compactMap { entry in
            entry.typeID == typeID ? clippedSpan(entry, to: bounds, now: nowSeconds) : nil
        }
        return SecondSpan.union(&spans).map(\.dateInterval)
    }

    // MARK: - Internals

    /// Parent to children, from `types`. A parent is any id some type names as its parent.
    private struct Hierarchy {
        var childrenByParent: [UUID: [UUID]] = [:]

        init(_ types: [ActivityType]) {
            for type in types {
                guard let parent = type.parentID, parent != type.id else { continue }
                childrenByParent[parent, default: []].append(type.id)
            }
        }
    }

    /// The entry's span in whole seconds, running entries ending at `now`, cut to `bounds`.
    private static func clippedSpan(_ entry: Entry, to bounds: SecondSpan, now: Int) -> SecondSpan? {
        let start = max(SecondSpan.seconds(entry.start), bounds.start)
        let end = min(entry.end.map(SecondSpan.seconds) ?? now, bounds.end)
        return end > start ? SecondSpan(start: start, end: end) : nil
    }

    private static func summarize(_ spansByType: [UUID: [SecondSpan]], hierarchy: Hierarchy) -> TimeSummary {
        var unions: [UUID: [SecondSpan]] = [:]
        var own: [UUID: Int] = [:]
        var everything: [SecondSpan] = []
        for (typeID, spans) in spansByType {
            var spans = spans
            let union = SecondSpan.union(&spans)
            guard !union.isEmpty else { continue }
            unions[typeID] = union
            own[typeID] = SecondSpan.totalLength(union)
            everything.append(contentsOf: union)
        }

        var rollup = own
        var exclusive: [UUID: Int] = [:]
        for (parent, children) in hierarchy.childrenByParent {
            var childSpans = children.flatMap { unions[$0] ?? [] }
            let childUnion = SecondSpan.union(&childSpans)
            var combined = (unions[parent] ?? []) + childUnion
            let total = SecondSpan.totalLength(SecondSpan.union(&combined))
            guard total > 0 else { continue }
            rollup[parent] = total
            // The children's union lies inside the rollup, so what remains is time no child covers.
            let alone = total - SecondSpan.totalLength(childUnion)
            if alone > 0 { exclusive[parent] = alone }
        }

        return TimeSummary(trackedSeconds: SecondSpan.totalLength(SecondSpan.union(&everything)),
                           ownSeconds: own, rollupSeconds: rollup, exclusiveSeconds: exclusive)
    }

    /// Start dates and end seconds of each calendar day overlapping `bounds`. Day ends are
    /// clamped to `bounds.end` so the last day's pieces never pass the range.
    private static func days(covering bounds: SecondSpan, calendar: Calendar) -> (starts: [Date], ends: [Int]) {
        var starts: [Date] = []
        var ends: [Int] = []
        var probe = Date(timeIntervalSince1970: TimeInterval(bounds.start))
        // Asking for the day containing each previous day's end (rather than adding a day) keeps
        // this right where a time zone skips midnight and the day starts at 01:00.
        while let day = calendar.dateInterval(of: .day, for: probe) {
            let end = SecondSpan.seconds(day.end)
            if let previous = ends.last, end <= previous { break }
            starts.append(day.start)
            ends.append(min(end, bounds.end))
            if end >= bounds.end { break }
            probe = day.end
        }
        return (starts, ends)
    }

    /// The first index whose value is greater than `value`, or `values.count`. `values` is sorted.
    private static func firstIndex(in values: [Int], greaterThan value: Int) -> Int {
        var low = 0
        var high = values.count
        while low < high {
            let mid = (low + high) / 2
            if values[mid] > value { high = mid } else { low = mid + 1 }
        }
        return low
    }
}
