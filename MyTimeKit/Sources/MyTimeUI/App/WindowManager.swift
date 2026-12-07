import AppKit
import SwiftUI

/// Creates the main window and the settings window on demand and brings them forward.
/// The app has no Dock icon, so these are the only ways its windows appear.
@MainActor
final class WindowManager {
    private var mainWindow: NSWindow?
    private var settingsWindow: NSWindow?
    /// Whether the main window can be seen: off while it is closed, miniaturized, fully covered or
    /// on another Space, so its clocks stop ticking.
    private let mainPresence = ScreenPresence()
    private var mainObservers: [any NSObjectProtocol] = []
    private let makeMain: () -> AnyView
    private let makeSettings: () -> AnyView

    init(main: @escaping () -> AnyView, settings: @escaping () -> AnyView) {
        makeMain = main
        makeSettings = settings
    }

    func showMain() {
        let isNew = mainWindow == nil
        if isNew {
            let root = AnyView(OnScreenRoot(presence: mainPresence, content: makeMain()))
            let window = NSWindow(contentViewController: NSHostingController(rootView: root))
            window.title = "MyTime"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.setContentSize(NSSize(width: 1200, height: 780))
            window.contentMinSize = NSSize(width: 820, height: 520)
            window.isReleasedWhenClosed = false
            window.center()
            window.setFrameAutosaveName("MyTimeMainWindow")
            mainWindow = window
            observeVisibility(of: window, presence: mainPresence)
        }
        // On before it shows, so it opens with the current time; the occlusion state follows.
        mainPresence.isOnScreen = true
        present(mainWindow)
        // A new window puts the cursor in the first text field it finds. On Types that is the
        // selected type's name, where a stray keystroke would rename it.
        if isNew { mainWindow?.makeFirstResponder(nil) }
        // Showing a window does not always change what the user can see of it: it may stay on
        // another Space. No notification then corrects the flag set above, so it is checked once
        // the window has had time to come forward. If it becomes visible later, the occlusion
        // change says so.
        Timer.scheduledTimer(withTimeInterval: 1, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let window = self.mainWindow else { return }
                self.mainPresence.isOnScreen = window.isVisible && window.occlusionState.contains(.visible)
            }
        }
    }

    func showSettings() {
        if settingsWindow == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: makeSettings()))
            window.title = "MyTime Settings"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            window.setFrameAutosaveName("MyTimeSettingsWindow")
            settingsWindow = window
        }
        present(settingsWindow)
    }

    /// Keeps `presence` in step with what the user can see of `window`. The occlusion state covers
    /// a window that is covered, miniaturized, on another Space or ordered out; closing is handled
    /// as well, in case it arrives before the occlusion change.
    private func observeVisibility(of window: NSWindow, presence: ScreenPresence) {
        let center = NotificationCenter.default
        let update: @Sendable (Notification) -> Void = { [weak window] note in
            let isLeaving = note.name == NSWindow.willCloseNotification || note.name == NSWindow.didMiniaturizeNotification
            MainActor.assumeIsolated {
                guard let window else { return }
                presence.isOnScreen = !isLeaving && window.isVisible && window.occlusionState.contains(.visible)
            }
        }
        mainObservers = [
            NSWindow.didChangeOcclusionStateNotification, NSWindow.willCloseNotification,
            NSWindow.didMiniaturizeNotification,
        ].map { center.addObserver(forName: $0, object: window, queue: .main, using: update) }
    }

    /// Where a failure reported now should be shown.
    var alertPlacement: AlertPlacement {
        AlertPlacement.choose(main: mainWindow.map { AlertPlacement.MainWindowState(app: NSApp, window: $0) })
    }

    func bringAppForward() {
        (NSApp as ForcedActivation).activateInFrontOfOtherApps()
    }

    private func present(_ window: NSWindow?) {
        bringAppForward()
        window?.makeKeyAndOrderFront(nil)
        // If activation is refused anyway, the window is at least visible rather than buried.
        window?.orderFrontRegardless()
    }
}

/// A menu bar app has no Dock icon to click, so when the user asks for one of its windows from
/// the menu bar item or a global shortcut, the app has to bring itself forward. The cooperative
/// `activate()` is refused in exactly that situation, because another app is active and has not
/// yielded. The older call still works; reaching it through a protocol keeps its deprecation
/// warning to this one place.
@MainActor
private protocol ForcedActivation {
    func activateInFrontOfOtherApps()
}

extension NSApplication: ForcedActivation {
    @available(macOS, deprecated: 14.0, message: "Deliberate: see ForcedActivation")
    fileprivate func activateInFrontOfOtherApps() {
        activate(ignoringOtherApps: true)
    }
}
