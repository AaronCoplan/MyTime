import AppKit
import SwiftUI

/// Creates the main window and the settings window on demand and brings them forward.
/// The app has no Dock icon, so these are the only ways its windows appear.
@MainActor
final class WindowManager {
    private var mainWindow: NSWindow?
    private var settingsWindow: NSWindow?
    private let makeMain: () -> AnyView
    private let makeSettings: () -> AnyView

    init(main: @escaping () -> AnyView, settings: @escaping () -> AnyView) {
        makeMain = main
        makeSettings = settings
    }

    func showMain() {
        if mainWindow == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: makeMain()))
            window.title = "MyTime"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.setContentSize(NSSize(width: 1120, height: 760))
            window.contentMinSize = NSSize(width: 820, height: 520)
            window.isReleasedWhenClosed = false
            window.center()
            window.setFrameAutosaveName("MyTimeMainWindow")
            mainWindow = window
        }
        present(mainWindow)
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

    private func present(_ window: NSWindow?) {
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }
}
