import Observation
import SwiftUI

extension EnvironmentValues {
    /// Whether the window showing this view is on screen. The panel and the main window set it
    /// from their own state; everywhere else (snapshots, tests, previews) it stays true, so views
    /// draw as they always did.
    @Entry var isOnScreen = true
}

/// Once a second while the view is on screen, and not at all while it is not. A hidden window
/// keeps its SwiftUI views alive, and a plain periodic schedule would go on redrawing them every
/// second all day. The view keeps its identity either way; when it comes back on screen the
/// schedule changes, the view redraws at once and the ticking resumes.
struct EverySecond: TimelineSchedule {
    /// The first tick; later ones follow at whole intervals after it.
    var start: Date
    var isActive: Bool
    var interval: TimeInterval = 1

    init(from start: Date = .now, isActive: Bool) {
        self.start = start
        self.isActive = isActive
    }

    func entries(from startDate: Date, mode: TimelineScheduleMode) -> AnyIterator<Date> {
        guard isActive else {
            // One entry: draw once, then wait for the schedule to change.
            return AnyIterator(CollectionOfOne(startDate).makeIterator())
        }
        var ticks = PeriodicTimelineSchedule(from: start, by: interval).entries(from: startDate, mode: mode).makeIterator()
        return AnyIterator { ticks.next() }
    }
}

/// Whether one window is on screen, for the views inside it.
@MainActor
@Observable
final class ScreenPresence {
    var isOnScreen: Bool

    init(isOnScreen: Bool = false) {
        self.isOnScreen = isOnScreen
    }
}

/// The root of a window's content: passes the window's presence down as `isOnScreen`. The
/// content itself stays the same view, so nothing is rebuilt when the window shows or hides.
struct OnScreenRoot<Content: View>: View {
    let presence: ScreenPresence
    let content: Content

    var body: some View {
        content.environment(\.isOnScreen, presence.isOnScreen)
    }
}
