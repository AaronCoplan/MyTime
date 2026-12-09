import AppKit
import MyTimeCore
import Observation

/// What the menu bar item shows. Pure, so the wording can be tested.
struct MenuBarLabel: Equatable {
    var title: String
    /// The latest timer's color, or nil when nothing is running.
    var dotHex: String?
    var accessibilityLabel: String
    /// Seconds until the title next changes, or nil when it will not change on its own.
    var secondsUntilChange: Int?

    static func make(latest: (type: ActivityType, entry: Entry)?, runningCount: Int,
                     display: AppSettings.MenuBarDisplay, now: Date) -> MenuBarLabel {
        guard let latest else {
            return MenuBarLabel(title: "", dotHex: nil, accessibilityLabel: "MyTime, nothing running", secondsUntilChange: nil)
        }
        let elapsed = max(0, Int(now.timeIntervalSince(latest.entry.start)))
        let time = DurationFormat.menuBar(elapsed)
        let others = runningCount > 1 ? " +\(runningCount - 1)" : ""
        let title: String
        switch display {
        case .nameAndTime: title = "\(latest.type.name) \(time)\(others)"
        case .timeOnly: title = "\(time)\(others)"
        case .iconOnly: title = ""
        }
        let spoken = "MyTime, \(latest.type.name) \(time)" + (runningCount > 1 ? ", \(runningCount) timers running" : "")
        return MenuBarLabel(title: title, dotHex: latest.type.colorHex, accessibilityLabel: spoken,
                            secondsUntilChange: display == .iconOnly ? nil : 60 - elapsed % 60)
    }
}

/// Owns the menu bar item and keeps its label in step with the model.
///
/// From macOS 27 the system says when a click on the item asks for the panel, and knows the
/// panel is open until told otherwise: see the expanded interface delegate at the end. On
/// macOS 26 that does not exist and the item's action handles every click.
@MainActor
final class StatusItemController: NSObject, NSMenuDelegate {
    let item: NSStatusItem
    /// The item was activated and the system is leaving the panel to the app: any activation on
    /// macOS 26, and from macOS 27 one with no click behind it, as VoiceOver makes. `byMouse`
    /// is false for the latter.
    var onClick: (_ byMouse: Bool) -> Void = { _ in }
    /// macOS 27: a click on the item asks for the panel. Returns whether the panel is showing
    /// afterwards; it is not when that click closed a panel the system did not know was open.
    var onExpand: () -> Bool = { false }
    /// macOS 27: the system has ended what `onExpand` began.
    var onCollapse: () -> Void = {}
    var makeMenu: () -> NSMenu? = { nil }

    private let model: AppModel
    private let settings: AppSettings
    private var timer: Timer?
    private var shown: MenuBarLabel?
    private var systemObservers: [any NSObjectProtocol] = []
    /// True while the right-click menu is up. The system opens a session around it too.
    private var presentingMenu = false
    private var menuOpened = false
    /// True inside `statusItem(_:didBegin:)`, where the session is not ended directly.
    private var beginningSession = false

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
        if #available(macOS 27.0, *) {
            item.expandedInterfaceDelegate = self
        }
        track()
        observeClock()
    }

    /// True when the system tells the app when to show and hide the panel for a click.
    private var systemHandlesClicks: Bool {
        if #available(macOS 27.0, *) { return item.expandedInterfaceDelegate != nil }
        return false
    }

    /// The panel has closed. If the system thinks the item is still expanded, this tells it
    /// otherwise, so the next click opens the panel instead of ending a session that is over.
    func panelDidClose() {
        guard !beginningSession else { return }
        if #available(macOS 27.0, *) { item.expandedInterfaceSession?.cancel() }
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
        let label = MenuBarLabel.make(latest: model.latestRunning, runningCount: model.running.count,
                                      display: settings.menuBarDisplay, now: model.now())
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
            // One shot at the next minute boundary of the latest timer, rather than ticking every second.
            let next = Timer(timeInterval: TimeInterval(seconds) + 0.05, repeats: false) { [weak self] _ in
                Task { @MainActor in self?.refresh() }
            }
            next.tolerance = 0.5
            RunLoop.main.add(next, forMode: .common)
            timer = next
        }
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

    /// True when the item's action is running because of a mouse click that has only just
    /// happened. An activation without a click brings no event of its own, so the current event
    /// is then missing or left over from earlier; `eventAge` is how long ago it happened.
    nonisolated static func isMouseClick(eventType: NSEvent.EventType?, eventAge: TimeInterval?) -> Bool {
        guard eventType == .leftMouseUp, let eventAge else { return false }
        return eventAge <= 1
    }

    @objc private func clicked() {
        let event = NSApp.currentEvent
        let wantsMenu = event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true
        if wantsMenu, let menu = makeMenu() {
            present(menu)
            return
        }
        let age = event.map { ProcessInfo.processInfo.systemUptime - $0.timestamp }
        let byMouse = Self.isMouseClick(eventType: event?.type, eventAge: age)
        if byMouse && systemHandlesClicks {
            // The system reports clicks through the delegate and does not send them here as
            // well. If it ever did, handling both would open the panel and close it again.
            Log.note("menu bar item action for a click left to the system")
            return
        }
        onClick(byMouse)
    }

    private func present(_ menu: NSMenu) {
        Log.note("menu bar item menu shown")
        presentingMenu = true
        menuOpened = false
        menu.delegate = self
        // Attaching the menu only for this click keeps the left click free for the panel.
        item.menu = menu
        item.button?.performClick(nil)
        item.menu = nil
        // A menu that never came up will never close either, and the item must not wait for it.
        if !menuOpened { presentingMenu = false }
    }

    func menuWillOpen(_ menu: NSMenu) {
        menuOpened = true
    }

    func menuDidClose(_ menu: NSMenu) {
        Log.note("menu bar item menu closed")
        presentingMenu = false
        // Whatever session the system opened around the menu ends with it.
        panelDidClose()
    }
}

@available(macOS 27.0, *)
extension StatusItemController: @MainActor NSStatusItemExpandedInterfaceDelegate {
    /// The item was clicked. The system highlights it from here until the session ends, and
    /// while it lasts a click on the item does not begin another: the panel closes on that click
    /// as on any click outside it, and closing ends the session. A right-click or Control-click
    /// comes to the item's action instead, and the session around its menu is not the panel's.
    func statusItem(_ statusItem: NSStatusItem, didBegin session: NSStatusItemExpandedInterfaceSession) {
        Log.note("menu bar item session began\(presentingMenu ? " for the menu" : "")")
        guard !presentingMenu else { return }
        beginningSession = true
        let showing = onExpand()
        beginningSession = false
        if !showing {
            // This click closed a panel the system did not know was open, so there is nothing
            // to show. Ended once this call has returned, like any other session.
            Log.note("menu bar item session not needed: the panel stays closed")
            DispatchQueue.main.async { session.cancel() }
        }
    }

    func statusItemDidEndExpandedInterfaceSession(_ statusItem: NSStatusItem, animated: Bool) {
        Log.note("menu bar item session ended")
        guard !presentingMenu else { return }
        onCollapse()
    }
}
