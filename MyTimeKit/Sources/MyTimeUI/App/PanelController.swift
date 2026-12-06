import AppKit
import Carbon.HIToolbox
import SwiftUI

/// Shows the panel as a popover under the menu bar item and handles its keyboard shortcuts.
@MainActor
final class PanelController: NSObject, NSPopoverDelegate {
    private let popover = NSPopover()
    private let model: AppModel
    private let anchor: () -> NSStatusBarButton?
    private var keyMonitor: Any?

    init(model: AppModel, content: some View, anchor: @escaping () -> NSStatusBarButton?) {
        self.model = model
        self.anchor = anchor
        super.init()
        let host = NSHostingController(rootView: content)
        // The popover follows the SwiftUI content's own size as timers and types come and go.
        host.sizingOptions = .preferredContentSize
        popover.contentViewController = host
        popover.behavior = .transient
        popover.animates = false
        popover.delegate = self
    }

    var isShown: Bool { popover.isShown }

    func toggle() {
        isShown ? close() : show()
    }

    func show() {
        guard !isShown, let button = anchor() else { return }
        // Without activating, the popover would not become key and number keys would go elsewhere.
        NSApp.activate()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
        installKeyMonitor()
    }

    func close() {
        popover.performClose(nil)
    }

    func popoverDidClose(_ notification: Notification) {
        removeKeyMonitor()
    }

    // MARK: Keys

    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            return self.handle(event) ? nil : event
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }

    /// Esc closes; 1 to 9 toggle the type in that position, and with Option start it alone.
    private func handle(_ event: NSEvent) -> Bool {
        guard isShown, event.window === popover.contentViewController?.view.window else { return false }
        if event.keyCode == UInt16(kVK_Escape) {
            close()
            return true
        }
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard modifiers.isDisjoint(with: [.command, .control]),
              let digit = Self.digit(forKeyCode: event.keyCode), digit >= 1 else { return false }
        let types = model.displayTypes
        guard digit <= types.count else { return false }
        model.toggle(types[digit - 1].id, exclusive: modifiers.contains(.option))
        return true
    }

    /// Key codes rather than characters, so Option (which changes the character typed) still works.
    static func digit(forKeyCode code: UInt16) -> Int? {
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
