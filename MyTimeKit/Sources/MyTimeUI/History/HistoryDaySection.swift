import MyTimeCore
import SwiftUI

/// One day: heading with its total, the per-type timeline, then the table of entries.
struct HistoryDaySection: View {
    @Environment(AppModel.self) private var model
    let day: HistoryDay
    /// Every loaded entry, so timelines and totals see time from entries that started on other days.
    let entries: [Entry]
    let filter: HistoryFilter
    let state: HistoryScreenState
    let onSave: () -> Void
    let onDelete: () -> Void

    private var text: HistoryWeek { HistoryWeek(calendar: model.calendar) }

    var body: some View {
        let isLive = entries.contains { $0.isRunning && $0.start < day.interval.end }
            && model.now() >= day.interval.start
        VStack(alignment: .leading, spacing: 10) {
            // The day's totals and bars show minutes, and rebuilding them is the costly part of
            // this screen, so they follow the clock every ten seconds; each running row below
            // has its own once-a-second clock.
            HistoryTicking(isLive: isLive, interval: 10, now: model.now) { now in
                let timeline = HistoryGrouping.timeline(for: day.interval, entries: entries, types: model.types,
                                                        filter: filter, calendar: model.calendar, now: now)
                VStack(alignment: .leading, spacing: 10) {
                    header(total: timeline.totalSeconds, now: now)
                    if !timeline.content.lanes.isEmpty {
                        DayTimeline(timeline.content, calendar: model.calendar, labelWidth: 110, totalWidth: 56)
                            .padding(.vertical, 2)
                    }
                }
            }
            if !day.rows.isEmpty {
                table
            }
        }
    }

    private func header(total: Int, now: Date) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(text.heading(for: day.interval.start, now: now))
                .font(.system(size: 16, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
                .frame(maxWidth: .infinity, alignment: .leading)
            if day.hasApproximate {
                Text("Imported, clock times approximate")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.noticeText)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .overlay(RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(Theme.noticeBorder, style: StrokeStyle(lineWidth: 1, dash: [3, 2])))
            }
            Text("\(Text(DurationFormat.hoursMinutes(total)).fontWeight(.bold)) tracked")
                .font(.system(size: 13))
                .monospacedDigit()
        }
    }

    private var table: some View {
        VStack(spacing: 0) {
            HistoryColumns {
                ForEach(["Type", "Start", "End", "Duration", "Comment", ""], id: \.self) { title in
                    Text(title.uppercased())
                }
            }
            .font(.system(size: 11, weight: .semibold))
            .kerning(0.6)
            .foregroundStyle(Theme.secondaryText)
            .padding(.horizontal, HistoryStyle.rowPadding)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity)
            .background(Theme.tableHeader)
            .accessibilityHidden(true)

            ForEach(day.rows) { entry in
                hairline
                HistoryEntryRow(entry: entry, isEditing: state.editor?.original?.id == entry.id) {
                    state.editor = .editing(entry, now: model.now())
                }
                if state.editor?.original?.id == entry.id {
                    hairline
                    editor
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.hairline))
        .historyScrollsSideways()
    }

    @ViewBuilder private var editor: some View {
        if let draft = state.editorBinding {
            HistoryEntryEditor(draft: draft, isSaving: state.isSaving,
                               onSave: onSave,
                               onCancel: { state.editor = nil },
                               onDelete: onDelete)
                // As wide as the visible part of a table that scrolls sideways, so Save stays in view.
                .containerRelativeFrame(.horizontal, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var hairline: some View {
        Rectangle().fill(Theme.hairline).frame(height: 1)
    }
}

/// One entry in a day's table.
struct HistoryEntryRow: View {
    @Environment(AppModel.self) private var model
    let entry: Entry
    let isEditing: Bool
    let onEdit: () -> Void

    var body: some View {
        let text = HistoryWeek(calendar: model.calendar)
        let type = model.type(entry.typeID)
        let timeColor = entry.approximate ? Theme.secondaryText : Theme.text
        HistoryColumns {
            HStack(spacing: 8) {
                TypeDot(type?.colorHex ?? "#8A8F98")
                Text(type?.name ?? "Unknown type")
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Text(text.time(entry.start, approximate: entry.approximate))
                .foregroundStyle(timeColor)
                .lineLimit(1)
            Group {
                if let end = entry.end {
                    Text(text.endTime(end, start: entry.start, approximate: entry.approximate))
                        .foregroundStyle(timeColor)
                } else {
                    Text("running")
                        .fontWeight(.semibold)
                        .foregroundStyle(Theme.accent)
                }
            }
            .lineLimit(1)
            HistoryTicking(isLive: entry.isRunning, now: model.now) { now in
                Text(DurationFormat.clock(Int(entry.interval(now: now).duration)))
            }
            Text(entry.comment)
                .foregroundStyle(Theme.secondaryText)
                .lineLimit(2)
                .truncationMode(.tail)
            Button("Edit", action: onEdit)
                .buttonStyle(HistoryTextButtonStyle())
                .frame(maxWidth: .infinity, alignment: .trailing)
                .disabled(isEditing)
                .accessibilityLabel("Edit \(type?.name ?? "entry") from \(text.time(entry.start))")
        }
        .font(.system(size: 14))
        .monospacedDigit()
        .padding(.horizontal, HistoryStyle.rowPadding)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, minHeight: 44)
        .background(isEditing ? Theme.editorBackground : Color.clear)
    }
}
