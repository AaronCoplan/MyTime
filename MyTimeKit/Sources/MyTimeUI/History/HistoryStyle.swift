import SwiftUI

/// Sizes and the few colors History needs beyond `Theme`.
enum HistoryStyle {
    /// Filled button. Light is the mockup's accent; dark is a deeper blue than `Theme.accent` so
    /// white text stays readable on it.
    static let primaryFill = Theme.adaptive(light: "#1D4FB8", dark: "#3A68D0")

    static let pagePadding: CGFloat = 32
    static let rowPadding: CGFloat = 14
    /// Narrower than this and a table scrolls sideways rather than squeezing its columns.
    static let minimumTableWidth: CGFloat = HistoryColumns.minimumWidth + 2 * rowPadding
}

extension View {
    /// Fills the available width, but no less than `minimum`; narrower than that it scrolls sideways
    /// on its own, so headings and totals around it stay in view.
    func historyScrollsSideways(below minimum: CGFloat = HistoryStyle.minimumTableWidth) -> some View {
        ScrollView(.horizontal) {
            containerRelativeFrame(.horizontal) { length, _ in max(length, minimum) }
        }
        .scrollBounceBehavior(.basedOnSize)
    }
}

/// The table's columns: Type, Start, End, Duration, Comment and the Edit button. Type and Comment
/// share the spare width 1.4 : 2; the rest are fixed, so every row of every day lines up.
struct HistoryColumns: Layout {
    static let fixed: [CGFloat?] = [nil, 112, 112, 90, nil, 64]
    static let spacing: CGFloat = 12
    static let typeMinimum: CGFloat = 170
    static let commentMinimum: CGFloat = 120
    static var minimumWidth: CGFloat {
        fixed.compactMap { $0 }.reduce(0, +) + spacing * CGFloat(fixed.count - 1) + typeMinimum + commentMinimum
    }

    static func widths(for total: CGFloat) -> [CGFloat] {
        let fixedSum = fixed.compactMap { $0 }.reduce(0, +)
        let flexible = max(0, total - fixedSum - spacing * CGFloat(fixed.count - 1))
        var type = flexible * 1.4 / 3.4
        var comment = flexible - type
        if comment < commentMinimum {
            comment = commentMinimum
            type = max(typeMinimum, flexible - commentMinimum)
        }
        if type < typeMinimum {
            type = typeMinimum
            comment = max(commentMinimum, flexible - typeMinimum)
        }
        return fixed.enumerated().map { index, width in width ?? (index == 0 ? type : comment) }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? Self.minimumWidth
        let columns = Self.widths(for: width)
        let height = zip(subviews, columns).map { subview, column in
            subview.sizeThatFits(ProposedViewSize(width: column, height: nil)).height
        }.max() ?? 0
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        for (subview, column) in zip(subviews, Self.widths(for: bounds.width)) {
            let size = subview.sizeThatFits(ProposedViewSize(width: column, height: nil))
            subview.place(at: CGPoint(x: x, y: bounds.midY), anchor: .leading,
                          proposal: ProposedViewSize(width: column, height: size.height))
            x += column + Self.spacing
        }
    }
}

struct HistoryPrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .frame(minHeight: 34)
            .background(HistoryStyle.primaryFill, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).fill(.black.opacity(configuration.isPressed ? 0.15 : 0)))
            .opacity(isEnabled ? 1 : 0.45)
            .contentShape(RoundedRectangle(cornerRadius: 8))
    }
}

struct HistorySecondaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13))
            .padding(.horizontal, 14)
            .frame(minHeight: 34)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.controlBorder))
            .overlay(RoundedRectangle(cornerRadius: 8).fill(.primary.opacity(configuration.isPressed ? 0.08 : 0)))
            .opacity(isEnabled ? 1 : 0.45)
            .contentShape(RoundedRectangle(cornerRadius: 8))
    }
}

/// A text-only button, such as "Edit" in a row or "Delete entry" in the editor.
struct HistoryTextButtonStyle: ButtonStyle {
    var color: Color = Theme.accent
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13))
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .frame(minHeight: 30)
            .opacity(configuration.isPressed || !isEnabled ? 0.45 : 1)
            .contentShape(Rectangle())
    }
}

/// Redraws on a timer while `isLive` and the window is on screen, so running durations tick;
/// otherwise draws once. A closed or covered window keeps its views, and without the on-screen
/// check they went on redrawing every second all day.
struct HistoryTicking<Content: View>: View {
    let isLive: Bool
    /// Seconds between redraws: 1 for a clock that shows seconds, more where only minutes show.
    var interval: TimeInterval = 1
    let now: () -> Date
    @ViewBuilder let content: (Date) -> Content
    @Environment(\.isOnScreen) private var isOnScreen

    var body: some View {
        if isLive {
            TimelineView(schedule) { _ in content(now()) }
        } else {
            content(now())
        }
    }

    private var schedule: EverySecond {
        var schedule = EverySecond(isActive: isOnScreen)
        schedule.interval = interval
        return schedule
    }
}
