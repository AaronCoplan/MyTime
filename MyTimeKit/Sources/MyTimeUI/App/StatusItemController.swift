import AppKit
import MyTimeCore
import Observation

/// What the menu bar item shows. Pure, so the wording can be tested.
struct MenuBarLabel: Equatable {
    var title: String
    /// The latest timer's color, or nil when nothing is running.
    var dotHex: String?
    var accessibilityLabel: String
    /// Whole seconds of the timer until the title next changes, or nil when it will not change
    /// on its own.
    var secondsUntilChange: Int?

    /// The time is hours and minutes ("0:42"), with seconds as well ("0:42:10") when `showsSeconds`.
    static func make(latest: (type: ActivityType, entry: Entry)?, runningCount: Int,
                     display: AppSettings.MenuBarDisplay, showsSeconds: Bool = false, now: Date) -> MenuBarLabel {
        guard let latest else {
            return MenuBarLabel(title: "", dotHex: nil, accessibilityLabel: "MyTime, nothing running", secondsUntilChange: nil)
        }
        let elapsed = max(0, Int(now.timeIntervalSince(latest.entry.start)))
        let time = showsSeconds ? DurationFormat.clock(elapsed) : DurationFormat.menuBar(elapsed)
        let others = runningCount > 1 ? " +\(runningCount - 1)" : ""
        let title: String
        switch display {
        case .nameAndTime: title = "\(latest.type.name) \(time)\(others)"
        case .timeOnly: title = "\(time)\(others)"
        case .iconOnly: title = ""
        }
        let spoken = "MyTime, \(latest.type.name) \(time)" + (runningCount > 1 ? ", \(runningCount) timers running" : "")
        let untilChange = showsSeconds ? 1 : 60 - elapsed % 60
        return MenuBarLabel(title: title, dotHex: latest.type.colorHex, accessibilityLabel: spoken,
                            secondsUntilChange: display == .iconOnly ? nil : untilChange)
    }
}

/// Owns the menu bar item and keeps its label in step with the model.
@MainActor
final class StatusItemController: NSObject {
    let item: NSStatusItem
    var onClick: () -> Void = {}
    var makeMenu: () -> NSMenu? = { nil }

    private let model: AppModel
    private let settings: AppSettings
    private var timer: Timer?
    private var shown: MenuBarLabel?
    private var systemObservers: [any NSObjectProtocol] = []

    init(model: AppModel, settings: AppSettings) {
        self.model = model
        self.settings = settings
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()
        item.autosaveName = "MyTimeStatusItem"
        if let button = item.button {
            button.target = self
            button.action = #selector(clicked)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.imagePosition = .imageLeading
        }
        track()
        observeClock()
    }

    /// The minute timer does not count time asleep, and nothing in the model changes on wake or
    /// when the clock is set, so without this the label would show the old time until the timer
    /// next fires, up to a minute later.
    private func observeClock() {
        let refresh: @Sendable (Notification) -> Void = { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        systemObservers = [
            NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil,
                                                              queue: .main, using: refresh),
            NotificationCenter.default.addObserver(forName: .NSSystemClockDidChange, object: nil, queue: .main,
                                                   using: refresh),
        ]
    }

    var button: NSStatusBarButton? { item.button }

    /// Re-renders now and again whenever anything the label depends on changes.
    private func track() {
        withObservationTracking {
            refresh()
        } onChange: { [weak self] in
            Task { @MainActor in self?.track() }
        }
    }

    private func refresh() {
        let now = model.now()
        let latest = model.latestRunning
        let label = MenuBarLabel.make(latest: latest, runningCount: model.running.count, display: settings.menuBarDisplay,
                                      showsSeconds: settings.menuBarShowsSeconds, now: now)
        if label != shown, let button = item.button {
            shown = label
            button.image = Self.dotImage(hex: label.dotHex)
            button.attributedTitle = NSAttributedString(
                string: label.title.isEmpty ? "" : " " + label.title,
                attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .medium)])
            button.setAccessibilityLabel(label.accessibilityLabel)
        }
        timer?.invalidate()
        timer = nil
        if let seconds = label.secondsUntilChange {
            // One shot at the latest timer's next whole minute, or its next whole second when
            // seconds are shown, rather than a repeating tick.
            let sinceStart = latest.map { now.timeIntervalSince($0.entry.start) } ?? 0
            let delay = Self.wait(forSeconds: seconds, sinceStart: sinceStart)
            let next = Timer(timeInterval: delay + 0.05, repeats: false) { [weak self] _ in
                Task { @MainActor in self?.refresh() }
            }
            // Loose for a minute, tight for a second, so shown seconds tick evenly.
            next.tolerance = min(0.5, delay / 10)
            RunLoop.main.add(next, forMode: .common)
            timer = next
        }
    }

    /// How long until the label changes: `seconds` whole seconds of the timer, less the part of a
    /// second it is already into. Each tick then lands on the timer's own seconds; waiting whole
    /// seconds from whenever the last tick was handled would land a little later every time.
    nonisolated static func wait(forSeconds seconds: Int, sinceStart: TimeInterval) -> TimeInterval {
        TimeInterval(seconds) - (sinceStart - sinceStart.rounded(.down))
    }

    /// A filled dot in the type's color while something runs, a hollow ring otherwise.
    static func dotImage(hex: String?) -> NSImage {
        let size = NSSize(width: 11, height: 11)
        if let hex {
            let color = Theme.typeNSColor(hex)
            let image = NSImage(size: size, flipped: false) { rect in
                color.setFill()
                NSBezierPath(ovalIn: rect.insetBy(dx: 0.5, dy: 0.5)).fill()
                return true
            }
            image.isTemplate = false
            return image
        }
        let image = NSImage(size: size, flipped: false) { rect in
            NSColor.black.setStroke()
            let ring = NSBezierPath(ovalIn: rect.insetBy(dx: 1.25, dy: 1.25))
            ring.lineWidth = 1.5
            ring.stroke()
            return true
        }
        // A template image takes the menu bar's own text color.
        image.isTemplate = true
        return image
    }

    @objc private func clicked() {
        let event = NSApp.currentEvent
        let wantsMenu = event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true
        guard wantsMenu, let menu = makeMenu() else {
            onClick()
            return
        }
        // Attaching the menu only for this click keeps the left click free for the panel.
        item.menu = menu
        item.button?.performClick(nil)
        item.menu = nil
    }
}
