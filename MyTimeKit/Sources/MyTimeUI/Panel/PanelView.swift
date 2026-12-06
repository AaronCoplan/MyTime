import AppKit
import MyTimeCore
import SwiftUI

/// The menu bar panel: one row per type to start and stop it, today's timeline, and a footer.
/// It sits on the popover's own material, so nothing here paints an opaque background.
public struct PanelView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppActions.self) private var actions

    public init() {}

    public var body: some View {
        let content = PanelContent.make(types: model.displayTypes, running: model.running,
                                        calendar: model.calendar)
        VStack(spacing: 0) {
            if !model.isLoaded {
                // Avoids flashing "Add a type" before the first load.
                Color.clear.frame(height: 6)
            } else if content.isEmpty {
                PanelEmptyState { actions.openMainWindow(.types) }
            } else {
                // The clocks, totals and timeline all move with the second.
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    let now = model.now()
                    VStack(spacing: 0) {
                        if let label = content.runningLabel {
                            PanelHeader(label: label) { model.stopAll() }
                        } else {
                            Color.clear.frame(height: 6)
                        }
                        PanelTypeList(rows: content.rows, now: now) { id in
                            let option = NSApp.currentEvent?.modifierFlags.contains(.option) ?? false
                            model.toggle(id, exclusive: option)
                        }
                        Hairline().padding(.top, 6)
                        PanelToday(now: now)
                    }
                }
            }
            Hairline()
            PanelFooter(hint: content.keyHint,
                        openMain: { actions.openMainWindow(nil) },
                        openSettings: { actions.openSettings() })
        }
        .frame(width: 340)
        .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: Header

private struct PanelHeader: View {
    let label: String
    let stopAll: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            SectionLabel(label)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Stop all", action: stopAll)
                .buttonStyle(PanelTextButtonStyle(fontSize: 12, padding: EdgeInsets(top: 5, leading: 8, bottom: 5, trailing: 8)))
        }
        .frame(minHeight: 28)
        .padding(EdgeInsets(top: 10, leading: 14, bottom: 6, trailing: 8))
    }
}

// MARK: Type rows

private struct PanelTypeList: View {
    let rows: [PanelContent.Row]
    let now: Date
    let toggle: (UUID) -> Void

    var body: some View {
        if let height = PanelContent.listHeight(rowCount: rows.count) {
            ScrollView(.vertical) { list }
                .frame(height: height)
        } else {
            list
        }
    }

    private var list: some View {
        VStack(spacing: 0) {
            ForEach(rows) { row in
                PanelTypeRow(row: row, now: now) { toggle(row.id) }
            }
        }
    }
}

private struct PanelTypeRow: View {
    let row: PanelContent.Row
    let now: Date
    let action: () -> Void
    @Environment(\.locale) private var locale

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                TypeDot(row.colorHex)
                VStack(alignment: .leading, spacing: 1) {
                    Text(row.name)
                        .font(.system(size: 14, weight: row.isRunning ? .semibold : .regular))
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Text(row.subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.secondaryText)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let session = row.sessionText(now: now) {
                    Text(session)
                        .font(.system(size: 17, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                        .fixedSize()
                        .frame(minWidth: 84, alignment: .trailing)
                }
                PlayStopGlyph(isRunning: row.isRunning)
            }
            .padding(.leading, row.leadingInset)
            .padding(.trailing, 12)
            .frame(maxWidth: .infinity, minHeight: PanelContent.rowHeight, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(PanelRowButtonStyle(isRunning: row.isRunning))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.accessibilityLabel(now: now, locale: locale))
    }
}

/// Stop square while running, play triangle otherwise. Decorative: the row's label says it all.
private struct PlayStopGlyph: View {
    let isRunning: Bool

    var body: some View {
        Group {
            if isRunning {
                RoundedRectangle(cornerRadius: 2)
                    .fill(Theme.accent)
                    .frame(width: 9, height: 9)
            } else {
                PlayTriangle()
                    .fill(Theme.secondaryText)
                    .frame(width: 12, height: 12)
            }
        }
        .frame(width: 22, height: 22)
        .accessibilityHidden(true)
    }
}

/// The mockup's 12×12 play glyph: (3, 1.5) → (3, 10.5) → (10.5, 6).
private struct PlayTriangle: Shape {
    func path(in rect: CGRect) -> Path {
        let unit = rect.width / 12
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + 3 * unit, y: rect.minY + 1.5 * unit))
        path.addLine(to: CGPoint(x: rect.minX + 3 * unit, y: rect.minY + 10.5 * unit))
        path.addLine(to: CGPoint(x: rect.minX + 10.5 * unit, y: rect.minY + 6 * unit))
        path.closeSubpath()
        return path
    }
}

private struct PanelRowButtonStyle: ButtonStyle {
    let isRunning: Bool
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(isRunning ? Theme.highlight : Color.clear)
            .overlay(Color.primary.opacity(configuration.isPressed ? 0.08 : (isHovered ? 0.04 : 0)))
            .onHover { isHovered = $0 }
    }
}

// MARK: Today

private struct PanelToday: View {
    let now: Date
    @Environment(AppModel.self) private var model

    var body: some View {
        let summary = model.todaySummary(now: now)
        let types = PanelContent.timelineTypes(model.displayTypes, summary: summary, running: model.running)
        let timeline = DayTimeline.Content.make(day: model.today, entries: model.todayEntries, types: types,
                                                allTypes: model.types, calendar: model.calendar, now: now)
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                SectionLabel("Today")
                Spacer()
                Text("\(Text(PanelContent.trackedText(summary.trackedSeconds)).bold()) tracked")
                    .font(.system(size: 13))
                    .monospacedDigit()
                    .foregroundStyle(Theme.text)
            }
            .accessibilityElement(children: .combine)
            if !timeline.lanes.isEmpty {
                // A little wider than the mockup's 92 so "Coding @ Work" fits indented at 12 pt.
                DayTimeline(timeline, calendar: model.calendar, labelWidth: 100)
            }
        }
        .padding(EdgeInsets(top: 10, leading: 14, bottom: 12, trailing: 14))
    }
}

// MARK: Empty state

private struct PanelEmptyState: View {
    let addType: () -> Void

    var body: some View {
        Button("Add a type", action: addType)
            .buttonStyle(.borderedProminent)
            .tint(Theme.accent)
            .controlSize(.large)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 28)
    }
}

// MARK: Footer

private struct PanelFooter: View {
    let hint: String?
    let openMain: () -> Void
    let openSettings: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            Button("Open MyTime", action: openMain)
                .buttonStyle(PanelTextButtonStyle(fontSize: 13, padding: EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8)))
            Spacer(minLength: 4)
            if let hint {
                Text(hint)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)
                Spacer(minLength: 4)
            }
            Button("Settings", action: openSettings)
                .buttonStyle(PanelTextButtonStyle(fontSize: 13, padding: EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8)))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
    }
}

// MARK: Shared pieces

private struct Hairline: View {
    var body: some View {
        Rectangle().fill(Theme.hairline).frame(height: 1)
    }
}

/// Accent-colored text that reads as a link, with a soft background on hover and press.
private struct PanelTextButtonStyle: ButtonStyle {
    let fontSize: CGFloat
    let padding: EdgeInsets
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: fontSize))
            .foregroundStyle(Theme.accent)
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color.primary.opacity(configuration.isPressed ? 0.1 : (isHovered ? 0.05 : 0))))
            .contentShape(Rectangle())
            .onHover { isHovered = $0 }
    }
}
