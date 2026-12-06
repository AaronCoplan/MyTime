import MyTimeCore
import SwiftUI

/// One day drawn as a lane per type: name, a bar showing when the type ran, and its total.
/// Used by the menu bar panel and by History.
public struct DayTimeline: View {
    public struct Lane: Identifiable, Equatable, Sendable {
        public var id: UUID
        public var name: String
        public var colorHex: String
        public var isChild: Bool
        public var segments: [DateInterval]
        public var totalSeconds: Int
    }

    public struct Content: Equatable, Sendable {
        public var lanes: [Lane]
        /// The hours the bars span.
        public var window: DateInterval
        public var trackedSeconds: Int
    }

    private let content: Content
    private let calendar: Calendar
    private let labelWidth: CGFloat
    private let totalWidth: CGFloat
    private let barHeight: CGFloat

    public init(_ content: Content, calendar: Calendar, labelWidth: CGFloat = 92, totalWidth: CGFloat = 48,
                barHeight: CGFloat = 16) {
        self.content = content
        self.calendar = calendar
        self.labelWidth = labelWidth
        self.totalWidth = totalWidth
        self.barHeight = barHeight
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(content.lanes) { lane in
                HStack(spacing: 8) {
                    Text(lane.name)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.bodyText)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .padding(.leading, lane.isChild ? 10 : 0)
                        .frame(width: labelWidth, alignment: .leading)
                    bar(for: lane)
                    Text(DurationFormat.hoursMinutes(lane.totalSeconds))
                        .font(.system(size: 12, weight: .semibold))
                        .monospacedDigit()
                        .frame(width: totalWidth, alignment: .trailing)
                }
                .accessibilityElement(children: .combine)
                // No day in the label: History shows past days too, and the heading above names the day.
                .accessibilityLabel("\(lane.name), \(DurationFormat.hoursMinutes(lane.totalSeconds))")
            }
            axis
        }
    }

    private func bar(for lane: Lane) -> some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 4).fill(Theme.track)
                ForEach(Array(lane.segments.enumerated()), id: \.offset) { _, segment in
                    let frame = Self.frame(of: segment, in: content.window, width: proxy.size.width)
                    RoundedRectangle(cornerRadius: min(4, frame.width / 2))
                        .fill(Theme.typeColor(lane.colorHex))
                        .frame(width: frame.width)
                        .offset(x: frame.minX)
                }
            }
        }
        .frame(height: barHeight)
    }

    private var axis: some View {
        GeometryReader { proxy in
            let marks = Self.axisMarks(for: content.window, calendar: calendar)
            // A plain number, so the alignment guides below do not have to capture the proxy.
            let barWidth = proxy.size.width
            let xs = marks.map { Self.position(of: $0.date, in: content.window) * barWidth }
            let font = NSFont.systemFont(ofSize: 10)
            let widths = marks.map { NSAttributedString(string: $0.label, attributes: [.font: font]).size().width }
            let shown = Set(Self.uncrowdedAxisLabels(xs: xs, widths: widths, barWidth: barWidth))
            ZStack(alignment: .topLeading) {
                // Pins the stack's leading edge to the bar's; labels are placed by their guides alone,
                // because guides that differ per label would otherwise shift the whole stack.
                Color.clear.frame(width: barWidth, height: 0)
                ForEach(Array(marks.enumerated()), id: \.offset) { index, mark in
                    Text(mark.label)
                        .opacity(shown.contains(index) ? 1 : 0)
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.secondaryText)
                        .fixedSize()
                        .alignmentGuide(.leading) { size in
                            -Self.axisLabelMinX(x: xs[index], width: size.width, barWidth: barWidth)
                        }
                }
            }
        }
        .frame(height: 12)
        .padding(.leading, labelWidth + 8)
        .padding(.trailing, totalWidth + 8)
        .accessibilityHidden(true)
    }

    // MARK: Layout maths (pure, so it can be tested)

    nonisolated static func position(of date: Date, in window: DateInterval) -> CGFloat {
        guard window.duration > 0 else { return 0 }
        return CGFloat(min(1, max(0, date.timeIntervalSince(window.start) / window.duration)))
    }

    /// The x offset and width of a segment, never narrower than 2 points so short stretches stay visible.
    nonisolated static func frame(of segment: DateInterval, in window: DateInterval, width: CGFloat) -> (minX: CGFloat, width: CGFloat) {
        let start = position(of: segment.start, in: window) * width
        let end = position(of: segment.end, in: window) * width
        let drawn = max(2, end - start)
        return (min(start, max(0, width - drawn)), drawn)
    }

    /// 8 AM to 6 PM, widened to whole hours when anything falls outside that, and kept inside the day.
    public nonisolated static func window(for day: DateInterval, covering spans: [DateInterval], calendar: Calendar) -> DateInterval {
        func hour(_ h: Int) -> Date { calendar.date(byAdding: .hour, value: h, to: day.start) ?? day.start }
        var start = hour(8)
        var end = hour(18)
        for span in spans {
            let clippedStart = max(span.start, day.start)
            let clippedEnd = min(span.end, day.end)
            guard clippedEnd > clippedStart else { continue }
            if clippedStart < start {
                start = calendar.dateInterval(of: .hour, for: clippedStart)?.start ?? clippedStart
            }
            if clippedEnd > end {
                let hourInterval = calendar.dateInterval(of: .hour, for: clippedEnd)
                end = hourInterval.map { $0.start == clippedEnd ? clippedEnd : $0.end } ?? clippedEnd
            }
        }
        return DateInterval(start: max(start, day.start), end: min(max(end, start), day.end))
    }

    /// A label every two hours (every three or four on a long window), with AM or PM on the first,
    /// the last and noon: "8 AM", "10", "12 PM", "2", "4", "6 PM".
    nonisolated static func axisMarks(for window: DateInterval, calendar: Calendar) -> [(date: Date, label: String)] {
        let hours = Int((window.duration / 3600).rounded())
        guard hours > 0 else { return [] }
        let step = hours <= 12 ? 2 : (hours <= 18 ? 3 : 4)
        var dates: [Date] = []
        var offset = 0
        while offset <= hours {
            dates.append(calendar.date(byAdding: .hour, value: offset, to: window.start) ?? window.start)
            offset += step
        }
        return dates.enumerated().map { index, date in
            let hour = calendar.component(.hour, from: date)
            let twelve = hour % 12 == 0 ? 12 : hour % 12
            let suffix = hour < 12 || hour == 24 ? "AM" : "PM"
            let named = index == 0 || index == dates.count - 1 || hour == 12
            return (date, named ? "\(twelve) \(suffix)" : "\(twelve)")
        }
    }

    /// Where an axis label starts: centered on its hour, but slid inward so it never leaves the bar.
    /// That makes labels at the ends hug them, and a last hour short of the end stay centered on it.
    nonisolated static func axisLabelMinX(x: CGFloat, width: CGFloat, barWidth: CGFloat) -> CGFloat {
        max(0, min(x - width / 2, barWidth - width))
    }

    /// Indices of the axis labels to draw when the bar is narrow (the menu bar panel): the first and
    /// last always, and each one between only if it keeps `gap` points clear of the labels kept
    /// beside it. `xs` are the hours' positions and `widths` the labels' widths, in points.
    nonisolated static func uncrowdedAxisLabels(xs: [CGFloat], widths: [CGFloat], barWidth: CGFloat,
                                                gap: CGFloat = 6) -> [Int] {
        guard xs.count > 2, widths.count == xs.count else { return Array(xs.indices) }
        let last = xs.count - 1
        func span(_ index: Int) -> (minX: CGFloat, maxX: CGFloat) {
            let minX = axisLabelMinX(x: xs[index], width: widths[index], barWidth: barWidth)
            return (minX, minX + widths[index])
        }
        var kept = [0]
        for index in 1..<last
        where span(index).minX >= span(kept[kept.count - 1]).maxX + gap && span(index).maxX + gap <= span(last).minX {
            kept.append(index)
        }
        return kept + [last]
    }
}

public extension DayTimeline.Content {
    /// Lanes for every type in `types` (already in display order) over one day.
    static func make(day: DateInterval, entries: [Entry], types: [ActivityType], allTypes: [ActivityType],
                     calendar: Calendar, now: Date) -> DayTimeline.Content {
        let summary = Totals.summary(entries: entries, types: allTypes, in: day, now: now)
        let lanes = types.map { type in
            DayTimeline.Lane(
                id: type.id, name: type.name, colorHex: type.colorHex, isChild: type.parentID != nil,
                segments: Totals.segments(entries: entries, typeID: type.id, in: day, now: now),
                totalSeconds: summary.rollupSeconds[type.id] ?? 0)
        }
        let window = DayTimeline.window(for: day, covering: lanes.flatMap(\.segments), calendar: calendar)
        return DayTimeline.Content(lanes: lanes, window: window, trackedSeconds: summary.trackedSeconds)
    }
}
