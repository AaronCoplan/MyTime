import AppKit

/// Where a failure is shown: in the main window, or in an alert of its own in front of
/// everything. Only the main window when the user is looking at it; anywhere else (a window on
/// another Space, behind another app, under a sheet) the failure would go unseen.
enum AlertPlacement: Equatable {
    case mainWindow
    case ownAlert

    /// What decides it, read from the app and its main window.
    struct MainWindowState: Equatable {
        var appIsActive: Bool
        var isVisible: Bool
        var isOnActiveSpace: Bool
        var isMiniaturized: Bool
        var isKey: Bool
        var hasAttachedSheet: Bool
    }

    /// `main` is nil when the main window has never been opened.
    static func choose(main: MainWindowState?) -> AlertPlacement {
        guard let main, main.appIsActive, main.isVisible, main.isOnActiveSpace, !main.isMiniaturized,
              main.isKey, !main.hasAttachedSheet else { return .ownAlert }
        return .mainWindow
    }
}

extension AlertPlacement.MainWindowState {
    @MainActor
    init(app: NSApplication, window: NSWindow) {
        self.init(appIsActive: app.isActive, isVisible: window.isVisible, isOnActiveSpace: window.isOnActiveSpace,
                  isMiniaturized: window.isMiniaturized, isKey: window.isKeyWindow,
                  hasAttachedSheet: window.attachedSheet != nil)
    }
}
