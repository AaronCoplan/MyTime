import AppKit
import Carbon.HIToolbox
import SwiftUI

/// The window the panel lives in. A borderless window refuses key status by default; this one
/// takes it. Because it is a non-activating panel it can be key while another app stays active,
/// so the number keys work the moment the panel opens and the user's own app keeps its place
/// when it closes. (A popover cannot do this: it only takes keys once the whole app is active,
/// and macOS does not let a background app activate itself from a global shortcut.)
private final class PanelWindow: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// Keys nothing in the panel wants would otherwise make the system beep.
    override func keyDown(with event: NSEvent) {}
}

/// Shows the panel under the menu bar item and handles its keyboard shortcuts.
@MainActor
final class PanelController: NSObject, NSWindowDelegate {
    private let window: PanelWindow
    private let host: NSHostingController<AnyView>
    /// Off while the panel is hidden, so its clocks stop ticking.
    private let presence: ScreenPresence
    private let model: AppModel
    private let anchor: () -> NSStatusBarButton?
    private var keyMonitor: Any?
    private var outsideClickMonitor: Any?
    private var sizeObservation: NSKeyValueObservation?
    /// When a panel the system did not know about last closed because the user turned to
    /// something else, in system uptime. See `toggleFromMenuBarItem`.
    private var dismissedAt: TimeInterval = 0
    /// True while the panel is showing because the system asked for it (macOS 27). The system
    /// then knows it is open and does not report the click that closes it as a new one.
    private var openedForSystem = false

    private static let cornerRadius: CGFloat = 12
    /// Space between the menu bar and the top of the panel.
    private static let gap: CGFloat = 5

    init(model: AppModel, content: some View, anchor: @escaping () -> NSStatusBarButton?) {
        self.model = model
        self.anchor = anchor
        // A solid background, not a translucent material: over a dark window the popover material
        // turns mid-gray in light appearance and the secondary text loses its contrast.
        let shape = RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
        let presence = ScreenPresence()
        self.presence = presence
        host = NSHostingController(rootView: AnyView(OnScreenRoot(
            presence: presence,
            content: content
                .background(Theme.windowBackground)
                .clipShape(shape)
                .overlay(shape.strokeBorder(Theme.hairline, lineWidth: 1))
        )))
        // The non-activating style has to be there from the start; adding it later does not take.
        window = PanelWindow(contentRect: NSRect(x: 0, y: 0, width: 340, height: 200),
                             styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
                             backing: .buffered, defer: true)
        super.init()

        // The panel follows the SwiftUI content's own size as timers and types come and go.
        host.sizingOptions = .preferredContentSize

        window.contentView = host.view
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.level = .popUpMenu
        // Visible on every Space and over full-screen apps, like a menu.
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        window.isMovable = false
        window.hidesOnDeactivate = false
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.delegate = self
        window.setAccessibilityTitle("MyTime timers")

        sizeObservation = host.observe(\.preferredContentSize) { [weak self] _, _ in
            Task { @MainActor in self?.contentSizeChanged() }
        }
    }

    var isShown: Bool { window.isVisible }

    /// For the keyboard shortcut: closes the panel when it is open and opens it otherwise.
    func toggle() {
        if isShown { close() } else { show() }
    }

    /// For the menu bar item's action: the same, unless this is a mouse click whose own press
    /// has just closed the panel.
    ///
    /// On macOS 27 the menu bar item is drawn by a system process. A press on it is therefore a
    /// click outside the panel first, which closes it, and only a moment later a click on the
    /// item. Opening on that click would turn every click meant to close the panel into one
    /// that closes and reopens it. (macOS 26 has not been looked at; if the item is the app's
    /// own there, the press is not an outside click and the panel is simply still open here.)
    ///
    /// `byMouse` is false when nothing was pressed, as when VoiceOver activates the item. There is
    /// then no press to blame, and the newest one belongs to something else.
    func toggleFromMenuBarItem(byMouse: Bool) {
        if isShown {
            close()
        } else if !(byMouse && closedByNewestPress()) {
            show()
        }
    }

    /// macOS 27: the system reports a click on the item and from here on knows the panel is
    /// open. Returns whether it is.
    ///
    /// It is not when the click was closing a panel the system did not know about, one opened by
    /// the keyboard shortcut or by VoiceOver. A panel opened here never needs that check: while
    /// the system knows it is open, a click on the item is not reported as a new one.
    func openForSystem() -> Bool {
        if isShown {
            close()
            return false
        }
        if closedByNewestPress() { return false }
        show()
        openedForSystem = true
        return true
    }

    /// True, once, when the newest press anywhere is what dismissed the panel. For a click on the
    /// item that press is its own: nothing else can be pressed between the two.
    private func closedByNewestPress() -> Bool {
        let now = ProcessInfo.processInfo.systemUptime
        let sincePress = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .leftMouseDown)
        guard Self.pressClosedPanel(dismissedAt: dismissedAt, pressBeganAt: now - sincePress) else { return false }
        // One press closes the panel once. Should something reach here with no press of its own,
        // it is held up this one time and not again.
        dismissedAt = 0
        Log.note("menu bar item click left the panel closed: its own press closed it")
        return true
    }

    /// True when the panel was dismissed no earlier than the press behind a click began, in
    /// system uptime. The click is the end of that press, so the dismissal came during it and
    /// the click must not open the panel again. How long the button was held makes no difference.
    nonisolated static func pressClosedPanel(dismissedAt: TimeInterval, pressBeganAt: TimeInterval) -> Bool {
        dismissedAt >= pressBeganAt - pressSlack
    }

    /// The dismissal is noted after the press that caused it, never before; this only absorbs
    /// rounding between the two clocks read. Two presses cannot be this close together.
    private nonisolated static let pressSlack: TimeInterval = 0.02

    func show() {
        guard !isShown else { return }
        // Before laying out, so the panel opens with the current time rather than the time it closed at.
        presence.isOnScreen = true
        place()
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(host.view)
        installMonitors()
        anchor()?.highlight(true)
        Log.note("panel shown, key \(window.isKeyWindow), frame \(window.frame)")
    }

    /// Called after the panel closes, whatever closed it.
    var onClose: () -> Void = {}

    func close() {
        guard isShown else { return }
        removeMonitors()
        window.orderOut(nil)
        presence.isOnScreen = false
        anchor()?.highlight(false)
        Log.note("panel closed")
        openedForSystem = false
        onClose()
    }

    func windowDidResignKey(_ notification: Notification) {
        dismiss(because: "it lost key status")
    }

    /// Closes the panel because the user turned to something else. Unless the system knew the
    /// panel was open, this notes when, so that a click on the menu bar item can tell whether
    /// its own press did it.
    private func dismiss(because reason: String) {
        guard isShown else { return }
        if !openedForSystem { dismissedAt = ProcessInfo.processInfo.systemUptime }
        Log.note("panel dismissed: \(reason)")
        close()
    }

    // MARK: Size and position

    private func contentSizeChanged() {
        guard isShown else { return }
        place()
    }

    /// Sizes the window to its content and hangs it under the menu bar item, kept on screen.
    private func place() {
        host.view.layoutSubtreeIfNeeded()
        var size = host.preferredContentSize
        if size.width < 1 || size.height < 1 { size = host.view.fittingSize }
        guard size.width >= 1, size.height >= 1 else { return }

        let button = anchor()
        let screen = button?.window?.screen ?? NSScreen.main
        var anchorRect = NSRect.zero
        if let button, let buttonWindow = button.window {
            anchorRect = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
        } else if let screen {
            // No menu bar item to hang from: top right, where it would have been.
            anchorRect = NSRect(x: screen.frame.maxX - 40, y: screen.visibleFrame.maxY, width: 0, height: 0)
        }
        let frame = Self.frame(size: size, under: anchorRect, on: screen?.frame, gap: Self.gap)
        window.setFrame(frame, display: true)
        window.invalidateShadow()
    }

    /// Centered under `anchor`, pulled inside `screen` when it would otherwise hang off an edge.
    nonisolated static func frame(size: NSSize, under anchor: NSRect, on screen: NSRect?, gap: CGFloat) -> NSRect {
        var x = anchor.midX - size.width / 2
        var top = anchor.minY - gap
        if let screen {
            let margin: CGFloat = 8
            x = min(max(x, screen.minX + margin), max(screen.minX + margin, screen.maxX - size.width - margin))
            top = min(top, screen.maxY - gap)
            top = max(top, min(screen.maxY - gap, screen.minY + margin + size.height))
        }
        return NSRect(x: x.rounded(), y: (top - size.height).rounded(), width: size.width, height: size.height)
    }

    // MARK: Keys and clicks

    private func installMonitors() {
        if keyMonitor == nil {
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self else { return event }
                return self.handle(event) ? nil : event
            }
        }
        if outsideClickMonitor == nil {
            // A click in another app usually takes key status away, which already closes the
            // panel; this covers the places where it does not, such as the desktop or the menu bar.
            // The menu bar includes MyTime's own item: see `toggleFromMenuBarItem`.
            outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                Task { @MainActor in self?.dismiss(because: "a click outside it") }
            }
        }
    }

    private func removeMonitors() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        if let outsideClickMonitor { NSEvent.removeMonitor(outsideClickMonitor) }
        keyMonitor = nil
        outsideClickMonitor = nil
    }

    /// What a key press in the panel does.
    enum KeyAction: Equatable {
        case close
        /// Toggle the type at this position in `AppModel.displayTypes`; `exclusive` starts it alone.
        case toggle(index: Int, exclusive: Bool)
        /// A key the panel handles, held down: the repeats are dropped, quietly.
        case ignore
        /// Not the panel's key.
        case pass
    }

    /// Esc closes; 1 to 9 toggle the type in that position, and with Option start it alone.
    /// Holding a key does not repeat it, so a held 1 cannot start and stop a timer over and over.
    nonisolated static func keyAction(keyCode: UInt16, modifiers: NSEvent.ModifierFlags, isRepeat: Bool,
                                      typeCount: Int) -> KeyAction {
        let modifiers = modifiers.intersection(.deviceIndependentFlagsMask)
        if keyCode == UInt16(kVK_Escape) { return isRepeat ? .ignore : .close }
        guard modifiers.isDisjoint(with: [.command, .control]),
              let digit = digit(forKeyCode: keyCode), digit >= 1, digit <= typeCount else { return .pass }
        return isRepeat ? .ignore : .toggle(index: digit - 1, exclusive: modifiers.contains(.option))
    }

    private func handle(_ event: NSEvent) -> Bool {
        guard isShown, event.window === window else { return false }
        let types = model.displayTypes
        switch Self.keyAction(keyCode: event.keyCode, modifiers: event.modifierFlags, isRepeat: event.isARepeat,
                              typeCount: types.count) {
        case .close:
            close()
        case .toggle(let index, let exclusive):
            model.toggle(types[index].id, exclusive: exclusive)
        case .ignore:
            break
        case .pass:
            return false
        }
        return true
    }

    /// Key codes rather than characters, so Option (which changes the character typed) still works.
    nonisolated static func digit(forKeyCode code: UInt16) -> Int? {
        let table: [Int: Int] = [
            kVK_ANSI_1: 1, kVK_ANSI_2: 2, kVK_ANSI_3: 3, kVK_ANSI_4: 4, kVK_ANSI_5: 5,
            kVK_ANSI_6: 6, kVK_ANSI_7: 7, kVK_ANSI_8: 8, kVK_ANSI_9: 9,
            kVK_ANSI_Keypad1: 1, kVK_ANSI_Keypad2: 2, kVK_ANSI_Keypad3: 3, kVK_ANSI_Keypad4: 4,
            kVK_ANSI_Keypad5: 5, kVK_ANSI_Keypad6: 6, kVK_ANSI_Keypad7: 7, kVK_ANSI_Keypad8: 8,
            kVK_ANSI_Keypad9: 9,
        ]
        return table[Int(code)]
    }
}
