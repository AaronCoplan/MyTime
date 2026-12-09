import AppKit
import MyTimeCore
import SwiftUI
import UniformTypeIdentifiers

/// Entry point for the app target.
@MainActor
public enum MyTimeApplication {
    private static var delegate: AppDelegate?

    public static func run() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        self.delegate = delegate
        app.delegate = delegate
        // Menu bar only: no Dock icon.
        app.setActivationPolicy(.accessory)
        app.run()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var model: AppModel?
    private var settings: AppSettings?
    private let navigation = Navigation()
    private let actions = AppActions()
    /// Created on first use, so a copy that hands over to a running one installs nothing.
    private lazy var hotKeys = HotKeyCenter()
    /// Held for the life of the process: this copy owns the data directory.
    private var instanceLock: InstanceLock?
    private var statusItem: StatusItemController?
    private var panel: PanelController?
    private var windows: WindowManager?
    private var services: BackgroundServices?
    /// Set while the app waits to quit until the CSV copy is written.
    private var quitHold: QuitHold?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = MainMenu.make()
        do {
            let environment = try AppEnvironment.live()
            // Before anything else touches the data, the menu bar or the shortcuts.
            switch try InstanceLock.acquire(in: environment.dataDirectory) {
            case .acquired(let lock):
                instanceLock = lock
            case .heldElsewhere(let pid):
                Log.note("another copy holds the data directory, pid \(pid.map(String.init) ?? "unknown")")
                handOver(toCopyWith: pid)
                return
            }
            let store = try Store(location: .file(environment.databaseURL))
            let model = AppModel(store: store)
            let settings = AppSettings(defaults: environment.defaults)
            self.model = model
            self.settings = settings
            assemble(model: model, settings: settings, environment: environment)
            model.start()
            // Development only: made-up data must never reach the real database.
            if environment.profile != nil, environment.defaults.bool(forKey: "MyTimeSeedSampleData") {
                Task { try? await SampleData.seedIfEmpty(store, calendar: model.calendar, now: model.now()) }
            }
            handleLaunchArguments()
        } catch {
            // Without its database the app can do nothing useful, so say why and leave.
            let alert = NSAlert()
            alert.messageText = "MyTime can’t open its database"
            alert.informativeText = (error as? LocalizedError)?.errorDescription ?? String(describing: error)
            alert.runModal()
            NSApp.terminate(nil)
        }
    }

    /// Asks the copy that is already running to bring its window forward, then quits without
    /// having touched the data, the menu bar or the shortcuts.
    private func handOver(toCopyWith pid: pid_t?) {
        let current = NSRunningApplication.current
        let bundleID = Bundle.main.bundleIdentifier
        // The recorded pid is only trusted when it is still a copy of this app.
        let recorded = pid.flatMap(NSRunningApplication.init(processIdentifier:))
            .flatMap { $0.bundleIdentifier == bundleID && $0 != current ? $0 : nil }
        let other = recorded ?? bundleID.flatMap {
            NSRunningApplication.runningApplications(withBundleIdentifier: $0).first { $0 != current }
        }
        guard let url = other?.bundleURL else {
            NSApp.terminate(nil)
            return
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        // Opening an app that is already running sends it a reopen event, which shows its main window.
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, error in
            if let error { Log.note("handing over to the running copy failed: \(error.localizedDescription)") }
            Task { @MainActor in NSApp.terminate(nil) }
        }
    }

    private func assemble(model: AppModel, settings: AppSettings, environment: AppEnvironment) {
        let statusItem = StatusItemController(model: model, settings: settings)
        let panel = PanelController(
            model: model,
            content: PanelView().appEnvironment(model: model, settings: settings, navigation: navigation, actions: actions),
            anchor: { [weak statusItem] in statusItem?.button })
        let navigation = navigation
        let actions = actions
        let windows = WindowManager(
            main: { AnyView(MainWindowView().appEnvironment(model: model, settings: settings, navigation: navigation, actions: actions)) },
            settings: { AnyView(SettingsView().appEnvironment(model: model, settings: settings, navigation: navigation, actions: actions)) })

        statusItem.onClick = { [weak panel] byMouse in panel?.toggleFromMenuBarItem(byMouse: byMouse) }
        statusItem.onExpand = { [weak panel] in
            guard let panel else { return false }
            // The same rule as any click: this one may be closing a panel the keyboard shortcut opened.
            panel.toggleFromMenuBarItem(byMouse: true)
            return panel.isShown
        }
        statusItem.onCollapse = { [weak panel] in panel?.close() }
        panel.onClose = { [weak statusItem] in statusItem?.panelDidClose() }
        statusItem.makeMenu = { [weak self] in self?.contextMenu() }

        actions.openMainWindow = { [weak panel, weak windows] section in
            panel?.close()
            if let section { navigation.section = section }
            windows?.showMain()
        }
        actions.openSettings = { [weak panel, weak windows] in
            panel?.close()
            windows?.showSettings()
        }
        actions.closePanel = { [weak panel] in panel?.close() }
        actions.quit = { NSApp.terminate(nil) }
        actions.chooseImportFile = { [weak self] in self?.chooseImportFile() }
        actions.showDatabaseInFinder = { NSWorkspace.shared.activateFileViewerSelecting([environment.databaseURL]) }

        self.statusItem = statusItem
        self.panel = panel
        self.windows = windows
        services = BackgroundServices(model: model, settings: settings, environment: environment)
        services?.start()
        trackHotKeys(settings: settings)
        trackAlerts(model: model)
    }

    /// Shows reported failures one at a time: in the main window when the user is looking at it,
    /// otherwise in an alert of its own (a timer toggled from the panel or a shortcut, say).
    /// Failures that arrive while one is on screen wait their turn.
    private func trackAlerts(model: AppModel) {
        withObservationTracking {
            _ = model.pendingAlerts
            _ = model.shownAlert
        } onChange: { [weak self] in
            // From the run loop, not a task: the alert of its own is modal, and a modal run loop
            // started inside a main-actor job keeps every other main-actor job waiting until it
            // ends. That would hold up store changes, the CSV copy, the backup and the menu bar's
            // clock for as long as the alert stays up.
            RunLoop.main.perform(inModes: [.common]) {
                MainActor.assumeIsolated {
                    // Re-armed before showing anything, so a failure reported while an alert is
                    // up is noticed, and shown once that one is dismissed.
                    self?.trackAlerts(model: model)
                    self?.showNextAlert(model: model)
                }
            }
        }
    }

    private func showNextAlert(model: AppModel) {
        guard model.shownAlert == nil, !model.pendingAlerts.isEmpty, let windows else { return }
        if windows.alertPlacement == .mainWindow {
            model.showNextAlert(inMainWindow: true)
            return
        }
        guard let failure = model.showNextAlert(inMainWindow: false) else { return }
        panel?.close()
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = failure.title
        alert.informativeText = failure.message
        windows.bringAppForward()
        alert.runModal()
        // Clearing it is a change the tracking sees, which shows the next one.
        model.alertDismissed()
    }

    /// Registers the global shortcuts now and again whenever the user changes one. While Settings
    /// records a shortcut neither is registered; both come back when the recording ends.
    private func trackHotKeys(settings: AppSettings) {
        var suspended = false
        var panelRegistered = true
        var stopAllRegistered = true
        withObservationTracking {
            suspended = settings.isRecordingHotKey
            let panelKey = settings.panelHotKey
            let stopAllKey = settings.stopAllHotKey
            panelRegistered = hotKeys.set(.panel, hotKey: suspended ? nil : panelKey) { [weak self] in
                self?.panel?.toggle()
            }
            stopAllRegistered = hotKeys.set(.stopAll, hotKey: suspended ? nil : stopAllKey) { [weak self] in
                self?.model?.stopAll()
            }
        } onChange: { [weak self] in
            Task { @MainActor in self?.trackHotKeys(settings: settings) }
        }
        // Outside the tracking, and only when they change, so this cannot trigger itself.
        guard !suspended else { return }
        if settings.panelHotKeyRefused == panelRegistered { settings.panelHotKeyRefused = !panelRegistered }
        if settings.stopAllHotKeyRefused == stopAllRegistered { settings.stopAllHotKeyRefused = !stopAllRegistered }
    }

    private func contextMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(withTitle: "Open MyTime", action: #selector(openMain), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit MyTime", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        return menu
    }

    @objc private func openMain() { actions.openMainWindow(nil) }
    @objc func openSettings() { actions.openSettings() }

    private func chooseImportFile() {
        actions.openMainWindow(nil)
        let open = NSOpenPanel()
        open.allowedContentTypes = [.commaSeparatedText, .plainText]
        open.allowsMultipleSelection = false
        open.canChooseDirectories = false
        open.message = "Choose a MyTime CSV file or an aTimeLogger export"
        open.prompt = "Open"
        guard open.runModal() == .OK, let url = open.url else { return }
        navigation.importFile = Navigation.ImportFile(url: url)
    }

    /// Development switches: `-MyTimeOpen panel|history|reports|types|settings` opens that surface
    /// at launch, and `-MyTimeImport <path>` opens the import sheet for a file. The sandbox only
    /// lets the app read a path given this way if it is inside the app's own container.
    private func handleLaunchArguments() {
        let target = UserDefaults.standard.string(forKey: "MyTimeOpen")
        let importPath = UserDefaults.standard.string(forKey: "MyTimeImport")
        guard target != nil || importPath != nil else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self else { return }
            switch target {
            case "panel": panel?.show()
            case "settings": actions.openSettings()
            case let section?: actions.openMainWindow(Navigation.Section(rawValue: section))
            case nil: break
            }
            if let importPath {
                actions.openMainWindow(nil)
                navigation.importFile = Navigation.ImportFile(url: URL(fileURLWithPath: importPath))
            }
        }
    }

    /// Opening MyTime again (from Spotlight, the Finder or a second copy) is how the main window
    /// comes back, so it always does, even when it is open but behind other windows. The answer
    /// does not depend on `hasVisibleWindows`, which may count the menu bar item's own window.
    /// A change waits up to a minute before the CSV copy is written. Quitting first writes it, for
    /// up to about three seconds, so the copy left behind has everything the database has.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let exporter = services?.exporter, exporter.hasUnwrittenChanges else { return .terminateNow }
        // Asked again while the first answer is still owed.
        if quitHold != nil { return .terminateLater }
        // The hold's own deadline is the backstop; it comes just after the exporter's, which
        // answers first whenever main-actor tasks are running at all.
        let hold = QuitHold(deadline: 3.5) { finished in
            Log.note("quitting; CSV copy \(finished ? "written" : "not finished in time")")
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        quitHold = hold
        Task { @MainActor in
            hold.answer(finished: await exporter.finishWrites(within: .seconds(3)))
        }
        return .terminateLater
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        actions.openMainWindow(nil)
        return false
    }
}

/// An accessory app shows no menu bar of its own, but key equivalents such as ⌘C, ⌘V, ⌘W and ⌘Q
/// are still routed through the main menu, so it has to exist.
@MainActor
enum MainMenu {
    static func make() -> NSMenu {
        let main = NSMenu()

        let app = NSMenu()
        app.addItem(withTitle: "Settings…", action: #selector(AppDelegate.openSettings), keyEquivalent: ",")
        app.addItem(.separator())
        app.addItem(withTitle: "Quit MyTime", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        main.addItem(submenu: app, title: "MyTime")

        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        main.addItem(submenu: edit, title: "Edit")

        let window = NSMenu(title: "Window")
        window.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        window.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        main.addItem(submenu: window, title: "Window")
        return main
    }
}

private extension NSMenu {
    func addItem(submenu: NSMenu, title: String) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = submenu
        addItem(item)
    }
}

public extension View {
    /// Everything a MyTime screen reads from the environment.
    func appEnvironment(model: AppModel, settings: AppSettings, navigation: Navigation, actions: AppActions) -> some View {
        environment(model).environment(settings).environment(navigation).environment(actions)
    }
}
