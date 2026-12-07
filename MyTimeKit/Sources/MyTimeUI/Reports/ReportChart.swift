import Charts
import MyTimeCore
import SwiftUI

/// The "By day" chart: one bar per day (or month), a parent's bar stacked from its children and
/// its "nothing else" part, other top-level types beside it in their own colors.
struct ReportChart: View {
    let report: Report
    let range: ReportRange
    @State private var width: CGFloat = 900

    var body: some View {
        Chart {
            ForEach(report.segments) { segment in
                BarMark(x: .value("Period", segment.bucketKey),
                        y: .value("Hours", Double(segment.seconds) / 3600),
                        width: .fixed(barWidth))
                    .foregroundStyle(Theme.typeColor(segment.colorHex))
                    .position(by: .value("Type", segment.group))
                    .cornerRadius(2)
                    .accessibilityLabel(accessibilityName(of: segment.bucketKey) + ", " + segment.name)
                    .accessibilityValue(DurationFormat.hoursMinutes(segment.seconds))
            }
        }
        .chartXScale(domain: report.buckets.map(\.key))
        .chartXAxis {
            AxisMarks(values: report.buckets.map(\.key)) { value in
                if let key = value.as(String.self), labelledKeys.contains(key), let bucket = bucket(key) {
                    AxisValueLabel(anchor: .top) {
                        VStack(spacing: 2) {
                            Text(bucket.label)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Theme.bodyText)
                            Text(totalText(bucket.trackedSeconds))
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.secondaryText)
                        }
                        .monospacedDigit()
                        .fixedSize()
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                AxisGridLine().foregroundStyle(Theme.hairline)
                AxisValueLabel(anchor: .trailing) {
                    if let hours = value.as(Double.self) {
                        Text(ReportFormat.axisHours(hours))
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.secondaryText)
                    }
                }
            }
        }
        .chartLegend(.hidden)
        .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
    }

    /// Every bucket when there is room, otherwise an even spread so the labels never collide.
    private var labelledKeys: Set<String> {
        let keys = report.buckets.map(\.key)
        let stride = Self.labelStride(count: keys.count, width: width - 40, labelWidth: labelWidth)
        return Set(keys.enumerated().compactMap { $0.offset % stride == 0 ? $0.element : nil })
    }

    /// The mockup's bars: about half of each day's slot, shared by the types beside each other,
    /// and never wider than 56 points.
    private var barWidth: CGFloat {
        let groups = max(1, Set(report.series.map(\.group)).count)
        let slot = (width - 40) / CGFloat(max(1, report.buckets.count))
        return max(2, min(56, slot * 0.55 / CGFloat(groups)))
    }

    /// Room the widest label needs, including a gap to its neighbour.
    private var labelWidth: CGFloat {
        let characters = report.buckets.map { max($0.label.count, totalText($0.trackedSeconds).count) }.max() ?? 0
        return CGFloat(characters) * 7 + 14
    }

    /// Show every `n`th label so that each shown label has `labelWidth` of the axis to itself.
    nonisolated static func labelStride(count: Int, width: CGFloat, labelWidth: CGFloat) -> Int {
        guard count > 0, width > 0 else { return 1 }
        let fitting = max(1, Int(width / labelWidth))
        return max(1, Int((Double(count) / Double(fitting)).rounded(.up)))
    }

    private func totalText(_ seconds: Int) -> String {
        ReportFormat.bucketTotal(seconds, range: range)
    }

    private func bucket(_ key: String) -> Report.Bucket? {
        report.buckets.first { $0.key == key }
    }

    private func accessibilityName(of key: String) -> String {
        bucket(key)?.label ?? ""
    }
}

/// The colors of the chart, in stacking order.
struct ReportLegend: View {
    let series: [Report.Series]

    var body: some View {
        TrailingFlowLayout(spacing: 16, lineSpacing: 6) {
            ForEach(series) { item in
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 3)
                        .fill(Theme.typeColor(item.colorHex))
                        .frame(width: 10, height: 10)
                    Text(item.name)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.bodyText)
                        .lineLimit(1)
                }
            }
        }
    }
}

/// Lays its children out in rows, right-aligned, starting a new row when one is full, so a long
/// legend wraps instead of pushing past the window.
struct TrailingFlowLayout: Layout {
    var spacing: CGFloat
    var lineSpacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = rows(for: subviews, width: proposal.width ?? .infinity)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + lineSpacing * CGFloat(max(0, rows.count - 1))
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(for: subviews, width: bounds.width) {
            var x = bounds.maxX - row.width
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2),
                                      proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + lineSpacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func rows(for subviews: Subviews, width: CGFloat) -> [Row] {
        var rows: [Row] = []
        var current = Row()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let needed = current.indices.isEmpty ? size.width : current.width + spacing + size.width
            if !current.indices.isEmpty && needed > width {
                rows.append(current)
                current = Row()
            }
            current.width = current.indices.isEmpty ? size.width : current.width + spacing + size.width
            current.height = max(current.height, size.height)
            current.indices.append(index)
        }
        if !current.indices.isEmpty { rows.append(current) }
        return rows
    }
}
