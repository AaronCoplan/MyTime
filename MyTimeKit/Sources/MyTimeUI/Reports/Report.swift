import Foundation
import MyTimeCore

/// Everything the Reports screen draws for one period. Every figure is read from `Totals`, so
/// overlapping time counts once and a parent's figure is its rollup.
struct Report: Equatable, Sendable {
    struct Share: Equatable, Sendable {
        var childName: String
        var parentName: String
        var childSeconds: Int
        var parentSeconds: Int
    }

    struct Row: Identifiable, Equatable, Sendable {
        enum Kind: Equatable, Sendable { case type, child, nothingElse, total }

        var id: String
        var kind: Kind
        var name: String
        /// Nil for the total row, which is drawn in the text color.
        var colorHex: String?
        var seconds: Int
        /// "57%"; empty on the total row.
        var share: String
        /// Length of the bar, 0 to 1.
        var fraction: Double
    }

    /// One bar position on the chart: a day, or a month for the long ranges.
    struct Bucket: Identifiable, Equatable, Sendable {
        var id: String { key }
        var key: String
        var start: Date
        var label: String
        var trackedSeconds: Int
    }

    /// What one color on the chart stands for.
    struct Series: Identifiable, Equatable, Sendable {
        enum Part: Equatable, Sendable {
            /// A child type, inside its parent's bar.
            case child(UUID)
            /// The parent's time that no child covers.
            case nothingElse(UUID)
            /// A type drawn whole: no children with time in the range.
            case whole(UUID)
        }

        var id: String
        var part: Part
        var name: String
        var colorHex: String
        /// The top-level type whose bar this series is part of.
        var group: UUID
    }

    /// One colored piece of one bar.
    struct Segment: Identifiable, Equatable, Sendable {
        var id: String { "\(bucketKey)/\(seriesID)" }
        var bucketKey: String
        var seriesID: String
        var name: String
        var colorHex: String
        var group: String
        var seconds: Int
    }

    var trackedSeconds = 0
    var trackedDays = 0
    /// The day with the most tracked time; the earliest such day on a tie.
    var longestDay: DaySummary?
    var share: Share?
    /// Types with time, then the total row. Only the total row when nothing was tracked.
    var rows: [Row] = []
    var buckets: [Bucket] = []
    /// Legend order, which is also the bottom-to-top order of each bar.
    var series: [Series] = []
    var segments: [Segment] = []

    var isEmpty: Bool { trackedSeconds == 0 }

    /// Nil when no day in the range has time.
    var averagePerTrackedDay: Int? { trackedDays > 0 ? trackedSeconds / trackedDays : nil }
}

extension Report {
    static func make(entries: [Entry], types: [ActivityType], range: ReportRange, interval: DateInterval,
                     calendar: Calendar, now: Date) -> Report {
        var report = Report()
        let summary = Totals.summary(entries: entries, types: types, in: interval, now: now)
        report.trackedSeconds = summary.trackedSeconds

        let days = Totals.byDay(entries: entries, types: types, in: interval, calendar: calendar, now: now)
            .filter { $0.summary.trackedSeconds > 0 }
        report.trackedDays = days.count
        report.longestDay = days.max { $0.summary.trackedSeconds < $1.summary.trackedSeconds }

        let tree = TypeTree(types)
        report.rows = rows(summary: summary, tree: tree)
        report.share = share(summary: summary, tree: tree)
        report.series = series(summary: summary, tree: tree)
        (report.buckets, report.segments) = chart(entries: entries, types: types, series: report.series,
                                                  range: range, interval: interval, calendar: calendar, now: now)
        return report
    }

    private static func rows(summary: TimeSummary, tree: TypeTree) -> [Row] {
        let tracked = summary.trackedSeconds
        func row(_ id: String, _ kind: Row.Kind, _ name: String, _ hex: String?, _ seconds: Int) -> Row {
            Row(id: id, kind: kind, name: name, colorHex: hex, seconds: seconds,
                share: kind == .total ? "" : ReportFormat.percent(seconds, of: tracked),
                fraction: tracked > 0 ? min(1, Double(seconds) / Double(tracked)) : 0)
        }
        var rows: [Row] = []
        for top in tree.tops {
            let rollup = summary.rollupSeconds[top.id] ?? 0
            guard rollup > 0 else { continue }
            rows.append(row(top.id.uuidString, .type, top.name, top.colorHex, rollup))
            let children = tree.children(of: top.id).filter { (summary.ownSeconds[$0.id] ?? 0) > 0 }
            for child in children {
                rows.append(row(child.id.uuidString, .child, child.name, child.colorHex, summary.ownSeconds[child.id] ?? 0))
            }
            if !children.isEmpty, let alone = summary.exclusiveSeconds[top.id], alone > 0 {
                rows.append(row("\(top.id.uuidString)-alone", .nothingElse, "\(top.name), nothing else", top.colorHex, alone))
            }
        }
        rows.append(row("total", .total, "Total tracked", nil, tracked))
        return rows
    }

    /// The child with the most time, against its parent's rollup.
    private static func share(summary: TimeSummary, tree: TypeTree) -> Share? {
        var best: Share?
        for top in tree.tops {
            let parentSeconds = summary.rollupSeconds[top.id] ?? 0
            guard parentSeconds > 0 else { continue }
            for child in tree.children(of: top.id) {
                let seconds = summary.ownSeconds[child.id] ?? 0
                if seconds > 0, seconds > (best?.childSeconds ?? 0) {
                    best = Share(childName: child.name, parentName: top.name,
                                 childSeconds: seconds, parentSeconds: parentSeconds)
                }
            }
        }
        return best
    }

    private static func series(summary: TimeSummary, tree: TypeTree) -> [Series] {
        var result: [Series] = []
        for top in tree.tops where (summary.rollupSeconds[top.id] ?? 0) > 0 {
            let children = tree.children(of: top.id).filter { (summary.ownSeconds[$0.id] ?? 0) > 0 }
            guard !children.isEmpty else {
                result.append(Series(id: top.id.uuidString, part: .whole(top.id), name: top.name,
                                     colorHex: top.colorHex, group: top.id))
                continue
            }
            for child in children {
                result.append(Series(id: child.id.uuidString, part: .child(child.id), name: child.name,
                                     colorHex: child.colorHex, group: top.id))
            }
            if (summary.exclusiveSeconds[top.id] ?? 0) > 0 {
                result.append(Series(id: "\(top.id.uuidString)-alone", part: .nothingElse(top.id),
                                     name: "\(top.name), nothing else", colorHex: top.colorHex, group: top.id))
            }
        }
        return result
    }

    private static func chart(entries: [Entry], types: [ActivityType], series: [Series], range: ReportRange,
                              interval: DateInterval, calendar: Calendar, now: Date) -> ([Bucket], [Segment]) {
        var buckets: [Bucket] = []
        var segments: [Segment] = []
        let groups = Dictionary(grouping: series, by: \.group)
        for (index, span) in bucketSpans(interval, unit: range.bucketUnit, calendar: calendar).enumerated() {
            let key = "b\(index)"
            let inBucket = entries.filter { $0.start < span.end && ($0.end ?? now) > span.start }
            let summary = Totals.summary(entries: inBucket, types: types, in: span, now: now)
            buckets.append(Bucket(key: key, start: span.start,
                                  label: ReportFormat.bucketLabel(span.start, range: range, calendar: calendar),
                                  trackedSeconds: summary.trackedSeconds))
            guard summary.trackedSeconds > 0 else { continue }
            let childPieces = groups.mapValues {
                childPieces($0, summary: summary, entries: inBucket, span: span, now: now)
            }
            for item in series {
                let seconds = switch item.part {
                case .whole(let id): summary.rollupSeconds[id] ?? 0
                case .nothingElse(let id): summary.exclusiveSeconds[id] ?? 0
                case .child(let id): childPieces[item.group]?[id] ?? 0
                }
                guard seconds > 0 else { continue }
                segments.append(Segment(bucketKey: key, seriesID: item.id, name: item.name, colorHex: item.colorHex,
                                        group: item.group.uuidString, seconds: seconds))
            }
        }
        return (buckets, segments)
    }

    /// How tall each child's piece of its parent's bar is. When children overlap one another, each
    /// child gets only the time not already covered by the children before it, so the pieces plus
    /// the "nothing else" piece make exactly the parent's rollup.
    private static func childPieces(_ series: [Series], summary: TimeSummary, entries: [Entry],
                                    span: DateInterval, now: Date) -> [UUID: Int] {
        let children = series.compactMap { item -> UUID? in
            if case .child(let id) = item.part { return id }
            return nil
        }
        guard let parent = series.first?.group, !children.isEmpty else { return [:] }
        let own = children.map { summary.ownSeconds[$0] ?? 0 }
        let childUnion = (summary.rollupSeconds[parent] ?? 0) - (summary.exclusiveSeconds[parent] ?? 0)
        if own.reduce(0, +) == childUnion {
            return Dictionary(uniqueKeysWithValues: zip(children, own))
        }
        var pieces: [UUID: Int] = [:]
        var covered = 0
        var included = Set<UUID>()
        for child in children {
            included.insert(child)
            let union = Totals.summary(entries: entries.filter { included.contains($0.typeID) }, types: [],
                                       in: span, now: now).trackedSeconds
            pieces[child] = union - covered
            covered = union
        }
        return pieces
    }

    /// The days (or months) that make up `interval`, each cut to it.
    static func bucketSpans(_ interval: DateInterval, unit: Calendar.Component, calendar: Calendar) -> [DateInterval] {
        var spans: [DateInterval] = []
        var probe = interval.start
        while probe < interval.end, let unitSpan = calendar.dateInterval(of: unit, for: probe) {
            let start = max(unitSpan.start, interval.start)
            let end = min(unitSpan.end, interval.end)
            if end > start { spans.append(DateInterval(start: start, end: end)) }
            guard unitSpan.end > probe else { break }
            probe = unitSpan.end
        }
        return spans
    }
}

/// Types arranged as the screens list them: top-level types, each with its children, by sort
/// order then name. Archived types are kept (old periods have time on them) and sort after the others.
struct TypeTree: Sendable {
    let tops: [ActivityType]
    private let childrenByParent: [UUID: [ActivityType]]

    init(_ types: [ActivityType]) {
        let ids = Set(types.map(\.id))
        func ordered(_ list: [ActivityType]) -> [ActivityType] {
            list.sorted {
                ($0.isArchived ? 1 : 0, $0.sortOrder, $0.name.lowercased()) <
                    ($1.isArchived ? 1 : 0, $1.sortOrder, $1.name.lowercased())
            }
        }
        tops = ordered(types.filter { type in type.parentID.map { !ids.contains($0) } ?? true })
        childrenByParent = Dictionary(grouping: types.filter { type in type.parentID.map(ids.contains) ?? false },
                                      by: { $0.parentID! })
            .mapValues(ordered)
    }

    func children(of id: UUID) -> [ActivityType] { childrenByParent[id] ?? [] }
}
