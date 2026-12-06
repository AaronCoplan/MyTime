import Foundation

/// Set operations on time spans. Every span is treated as half-open, `[start, end)`, so two spans
/// that touch share no time and zero-length spans contribute nothing.
public enum Intervals {
    /// The union, sorted by start, with overlapping and touching spans merged and zero-length ones dropped.
    public static func union(_ intervals: [DateInterval]) -> [DateInterval] {
        let sorted = intervals.filter { $0.duration > 0 }.sorted { $0.start < $1.start }
        var merged: [DateInterval] = []
        merged.reserveCapacity(sorted.count)
        for interval in sorted {
            if let last = merged.last, interval.start <= last.end {
                if interval.end > last.end {
                    merged[merged.count - 1] = DateInterval(start: last.start, end: interval.end)
                }
            } else {
                merged.append(interval)
            }
        }
        return merged
    }

    /// Length of the union: time covered by at least one span, counted once.
    public static func duration(_ intervals: [DateInterval]) -> TimeInterval {
        union(intervals).reduce(0) { $0 + $1.duration }
    }

    /// Each span cut to `range`, in the original order. Spans left with no length are dropped;
    /// nothing is merged.
    public static func clip(_ intervals: [DateInterval], to range: DateInterval) -> [DateInterval] {
        intervals.compactMap { interval in
            let start = max(interval.start, range.start)
            let end = min(interval.end, range.end)
            return end > start ? DateInterval(start: start, end: end) : nil
        }
    }

    /// The time covered by `a` and not by `b`, as a sorted union.
    public static func subtract(_ a: [DateInterval], _ b: [DateInterval]) -> [DateInterval] {
        let kept = union(a)
        let removed = union(b)
        var result: [DateInterval] = []
        var first = 0
        for interval in kept {
            var cursor = interval.start
            // `removed` is sorted and disjoint, so its ends are sorted too: anything ending at or
            // before this span's start can never affect a later span either.
            while first < removed.count && removed[first].end <= cursor { first += 1 }
            var index = first
            while index < removed.count && removed[index].start < interval.end {
                if removed[index].start > cursor {
                    result.append(DateInterval(start: cursor, end: removed[index].start))
                }
                cursor = max(cursor, removed[index].end)
                index += 1
            }
            if cursor < interval.end {
                result.append(DateInterval(start: cursor, end: interval.end))
            }
        }
        return result
    }
}

/// A half-open span of whole unix seconds. Totals work in integers so that a range's total is
/// exactly the sum of its days' totals, with no floating point drift at day boundaries.
struct SecondSpan: Hashable, Sendable {
    var start: Int
    var end: Int

    var length: Int { end - start }

    /// Sorts `spans` in place and returns their union, merging overlapping and touching spans.
    static func union(_ spans: inout [SecondSpan]) -> [SecondSpan] {
        spans.sort { $0.start < $1.start }
        var merged: [SecondSpan] = []
        merged.reserveCapacity(spans.count)
        for span in spans where span.end > span.start {
            if let last = merged.last, span.start <= last.end {
                if span.end > last.end { merged[merged.count - 1].end = span.end }
            } else {
                merged.append(span)
            }
        }
        return merged
    }

    static func totalLength(_ disjoint: [SecondSpan]) -> Int {
        disjoint.reduce(0) { $0 + $1.length }
    }

    /// Unix seconds, rounded down.
    static func seconds(_ date: Date) -> Int {
        Int(date.timeIntervalSince1970.rounded(.down))
    }

    var dateInterval: DateInterval {
        DateInterval(start: Date(timeIntervalSince1970: TimeInterval(start)),
                     end: Date(timeIntervalSince1970: TimeInterval(end)))
    }
}
