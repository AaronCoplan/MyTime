import AppKit
import SwiftUI
import Testing
@testable import MyTimeUI

@Suite struct EverySecondTests {
    private let start = Date(timeIntervalSinceReferenceDate: 1_000)

    @Test func onScreenItTicksEverySecondFromItsStart() {
        let schedule = EverySecond(from: start, isActive: true)
        let ticks = Array(schedule.entries(from: start.addingTimeInterval(2.5), mode: .normal).prefix(3))
        #expect(ticks.count == 3)
        #expect(zip(ticks, ticks.dropFirst()).allSatisfy { $1.timeIntervalSince($0) == 1 })
        #expect(ticks.allSatisfy { $0.timeIntervalSince(start).truncatingRemainder(dividingBy: 1) == 0 })
    }

    @Test func offScreenItDrawsOnceAndStops() {
        let schedule = EverySecond(from: start, isActive: false)
        let from = start.addingTimeInterval(5)
        #expect(Array(schedule.entries(from: from, mode: .normal)) == [from])
    }
}

/// Counts how often a ticking view is drawn, the way the panel and the sidebar tick.
@MainActor
private final class DrawCount {
    var value = 0
}

@MainActor
@Suite(.serialized) struct OnScreenTimelineTests {
    private struct Ticking: View {
        let count: DrawCount
        @Environment(\.isOnScreen) private var isOnScreen

        var body: some View {
            var schedule = EverySecond(isActive: isOnScreen)
            let _ = schedule.interval = 0.05
            TimelineView(schedule) { context in
                let _ = count.value += 1
                Text(context.date.timeIntervalSinceReferenceDate.description)
            }
        }
    }

    private func host(_ view: some View) -> NSWindow {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: -30_000, y: -30_000, width: 200, height: 40),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = NSHostingController(rootView: view)
        window.orderFrontRegardless()
        return window
    }

    @Test func aHiddenWindowStopsTickingAndResumesWhenShown() async throws {
        let count = DrawCount()
        let presence = ScreenPresence(isOnScreen: true)
        let window = host(OnScreenRoot(presence: presence, content: Ticking(count: count)))
        defer { window.orderOut(nil) }

        try await Task.sleep(for: .milliseconds(500))
        #expect(count.value >= 4, "ticks while on screen")

        presence.isOnScreen = false
        try await Task.sleep(for: .milliseconds(100))
        let atHide = count.value
        try await Task.sleep(for: .milliseconds(500))
        #expect(count.value - atHide <= 1, "no ticks while hidden")

        presence.isOnScreen = true
        let atShow = count.value
        #expect(await eventually(timeout: .milliseconds(200)) { count.value > atShow }, "draws at once when shown")
        try await Task.sleep(for: .milliseconds(500))
        #expect(count.value - atShow >= 4, "ticks again")
    }

    @Test func withoutAWindowThatTellsItKeepsTicking() async throws {
        // Snapshots and previews set nothing, so the view ticks as it always did.
        let count = DrawCount()
        let window = host(Ticking(count: count))
        defer { window.orderOut(nil) }
        try await Task.sleep(for: .milliseconds(500))
        #expect(count.value >= 4)
    }
}
