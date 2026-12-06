import AppKit
import MyTimeCore
import SwiftUI
import UniformTypeIdentifiers

extension EnvironmentValues {
    /// The period Reports opens on, for screenshots. Nil opens the current week.
    @Entry var reportsInitialPeriod: ReportPeriod?
}

/// Where the time went over a day, week, month, year or all time.
public struct ReportsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.reportsInitialPeriod) private var initialPeriod

    @State private var chosenPeriod: ReportPeriod?
    @State private var loaded: Loaded?

    /// One period's entries and the report built from them.
    private struct Loaded {
        var period: ReportPeriod
        var interval: DateInterval
        var entries: [Entry]
        var report: Report
    }

    private struct LoadKey: Equatable {
        var period: ReportPeriod
        var revision: Int
    }

    public init() {}

    private var period: ReportPeriod {
        // The anchor must not change from one redraw to the next: it is part of the load task's id,
        // so a fresh `now()` here would restart the load on every redraw. Midnight still moves it,
        // because the day change bumps `revision` and redraws.
        chosenPeriod ?? initialPeriod ?? ReportPeriod(range: .week, anchor: model.calendar.startOfDay(for: model.now()))
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                header
                if let loaded {
                    content(loaded)
                }
            }
            .padding(.top, 24)
            .padding(.horizontal, 32)
            .padding(.bottom, 40)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .task(id: LoadKey(period: period, revision: model.revision)) {
            await load(period)
        }
    }

    // MARK: Header

    /// One row when the window is wide enough, otherwise the period controls move to a second row.
    private var header: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                title
                Spacer(minLength: 12)
                periodControls
                exportButton
            }
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    title
                    Spacer(minLength: 12)
                    exportButton
                }
                periodControls
            }
        }
        .controlSize(.large)
    }

    private var title: some View {
        Text("Reports")
            .font(.system(size: 26, weight: .bold))
            .fixedSize()
    }

    private var periodControls: some View {
        HStack(spacing: 12) {
            Picker("Range", selection: rangeBinding) {
                ForEach(ReportRange.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            if period.canMove {
                HStack(spacing: 4) {
                    Button { move(-1) } label: { Image(systemName: "chevron.left") }
                        .help("Previous \(period.range.title.lowercased())")
                        .accessibilityLabel("Previous \(period.range.title.lowercased())")
                    Button { move(1) } label: { Image(systemName: "chevron.right") }
                        .help("Next \(period.range.title.lowercased())")
                        .accessibilityLabel("Next \(period.range.title.lowercased())")
                        .disabled(!period.canMoveForward(calendar: model.calendar, now: model.now()))
                }
            }
        }
    }

    private var exportButton: some View {
        Button("Export this range as CSV") { export() }
            // Only once the shown figures are this period's, so the file matches what is on screen.
            .disabled(loaded.map { $0.period != period || $0.entries.isEmpty } ?? true)
            .fixedSize()
    }

    private var rangeBinding: Binding<ReportRange> {
        Binding(get: { period.range }, set: { range in
            chosenPeriod = ReportPeriod(range: range, anchor: period.anchor)
        })
    }

    private func move(_ steps: Int) {
        chosenPeriod = period.moved(by: steps, calendar: model.calendar)
    }

    // MARK: Content

    @ViewBuilder
    private func content(_ loaded: Loaded) -> some View {
        let report = loaded.report
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(ReportFormat.periodTitle(loaded.period.range, interval: loaded.interval, calendar: model.calendar))
                .font(.system(size: 15, weight: .semibold))
            Text(ReportFormat.trackedDays(report.trackedDays))
                .font(.system(size: 13))
                .foregroundStyle(Theme.secondaryText)
        }
        tiles(report, range: loaded.period.range)
        if !report.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("By type").font(.system(size: 16, weight: .semibold))
                ReportTypeTable(rows: report.rows)
            }
        }
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                Text("By \(loaded.period.range.bucketUnit == .month ? "month" : "day")")
                    .font(.system(size: 16, weight: .semibold))
                    .fixedSize()
                Spacer(minLength: 16)
                ReportLegend(series: report.series)
            }
            if report.isEmpty {
                Text("No tracked time in this period")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.secondaryText)
                    .frame(maxWidth: .infinity, minHeight: 120)
                    .background(Theme.cardTint, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.hairline))
            } else {
                ReportChart(report: report, range: loaded.period.range)
                    .frame(height: 240)
            }
        }
    }

    private func tiles(_ report: Report, range: ReportRange) -> some View {
        HStack(alignment: .top, spacing: 16) {
            ReportTile(title: "Total tracked", value: DurationFormat.hoursMinutes(report.trackedSeconds), detail: nil)
            ReportTile(title: "Average per tracked day",
                       value: DurationFormat.hoursMinutes(report.averagePerTrackedDay ?? 0),
                       detail: report.longestDay.flatMap { longest in
                           range == .day ? nil : ReportFormat.longestDay(longest.day, seconds: longest.summary.trackedSeconds,
                                                                        range: range, calendar: model.calendar)
                       })
            if let share = report.share {
                ReportTile(title: ReportFormat.shareTitle(child: share.childName, parent: share.parentName),
                           value: ReportFormat.percent(share.childSeconds, of: share.parentSeconds),
                           detail: ReportFormat.shareDetail(child: share.childSeconds, parent: share.parentSeconds))
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Loading

    private func load(_ period: ReportPeriod) async {
        let calendar = model.calendar
        let types = model.types
        let now = model.now()
        let entries: [Entry]?
        let interval: DateInterval
        if period.range == .all {
            entries = await model.attempt { try await $0.allEntries() }
            interval = period.interval(calendar: calendar, now: now, earliest: entries?.first?.start)
        } else {
            interval = period.interval(calendar: calendar, now: now, earliest: nil)
            entries = await model.attempt { try await $0.entries(overlapping: interval) }
        }
        guard !Task.isCancelled else { return }
        guard let entries else {
            loaded = nil
            return
        }
        let report = await Self.build(entries: entries, types: types, period: period, interval: interval,
                                      calendar: calendar, now: now)
        guard !Task.isCancelled else { return }
        loaded = Loaded(period: period, interval: interval, entries: entries, report: report)

        // A running timer keeps adding time to the period; refresh the figures each minute
        // rather than every second, which would redraw the chart for nothing.
        while !Task.isCancelled, entries.contains(where: \.isRunning), interval.contains(now) {
            try? await Task.sleep(for: .seconds(60))
            guard !Task.isCancelled else { return }
            let report = await Self.build(entries: entries, types: types, period: period, interval: interval,
                                          calendar: calendar, now: model.now())
            guard !Task.isCancelled else { return }
            loaded?.report = report
        }
    }

    @concurrent
    private static func build(entries: [Entry], types: [ActivityType], period: ReportPeriod, interval: DateInterval,
                              calendar: Calendar, now: Date) async -> Report {
        Report.make(entries: entries, types: types, range: period.range, interval: interval,
                    calendar: calendar, now: now)
    }

    // MARK: Export

    private func export() {
        guard let loaded else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = ReportFormat.exportFileName(loaded.interval, calendar: model.calendar)
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let text = MyTimeCSV.encode(entries: loaded.entries, types: model.types,
                                    timeZone: model.calendar.timeZone, now: model.now())
        do {
            try Data(text.utf8).write(to: url, options: .atomic)
        } catch {
            model.alert = AppAlert(title: "Couldn’t export", error: error)
        }
    }
}

/// One figure in a bordered box.
private struct ReportTile: View {
    let title: String
    let value: String
    let detail: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 12))
                .foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            Text(value)
                .font(.system(size: 26, weight: .semibold))
                .monospacedDigit()
            if let detail {
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.secondaryText)
                    .monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 14)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.hairline))
        .accessibilityElement(children: .combine)
    }
}

/// The "By type" table: name, time, share of total tracked, and a bar.
private struct ReportTypeTable: View {
    let rows: [Report.Row]
    @State private var width: CGFloat = 900

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                if index > 0 { Rectangle().fill(Theme.hairline).frame(height: 1) }
                rowView(row)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.hairline))
        .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
    }

    /// The mockup's columns: name 1.2 parts (at least 190), time 90, share 56, bar 2 parts.
    private var nameWidth: CGFloat {
        let flexible = width - 28 - 90 - 56 - 3 * 14
        return max(190, flexible * 1.2 / 3.2)
    }

    private func rowView(_ row: Report.Row) -> some View {
        let isTotal = row.kind == .total
        let color = row.colorHex.map(Theme.typeColor) ?? Theme.bodyText
        return HStack(spacing: 14) {
            HStack(spacing: 8) {
                if !isTotal {
                    Circle().fill(color).frame(width: 10, height: 10)
                }
                Text(row.name).lineLimit(1).truncationMode(.tail)
            }
            .padding(.leading, row.kind == .child || row.kind == .nothingElse ? 22 : 0)
            .frame(width: nameWidth, alignment: .leading)
            Text(DurationFormat.hoursMinutes(row.seconds))
                .frame(width: 90, alignment: .trailing)
            Text(row.share)
                .foregroundStyle(Theme.secondaryText)
                .frame(width: 56, alignment: .trailing)
            ShareBar(fraction: row.fraction, color: color)
                .frame(maxWidth: .infinity)
        }
        .font(.system(size: 14, weight: isTotal ? .semibold : .regular))
        .monospacedDigit()
        .frame(minHeight: 44)
        .padding(.horizontal, 14)
        .background(isTotal ? Theme.tableHeader : Theme.windowBackground)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.name)
        .accessibilityValue([DurationFormat.hoursMinutes(row.seconds), row.share].filter { !$0.isEmpty }
            .joined(separator: ", "))
    }
}

private struct ShareBar: View {
    let fraction: Double
    let color: Color

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.track)
                if fraction > 0 {
                    Capsule().fill(color).frame(width: max(10, proxy.size.width * fraction))
                }
            }
        }
        .frame(height: 10)
    }
}
