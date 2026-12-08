import AppKit
import MyTimeCore
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

/// The settings window.
public struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    @Environment(AppActions.self) private var actions

    @State private var recorder: HotKeyRecorder
    @State private var loginItem = LoginItemState()
    @State private var batches: [ImportBatch] = []
    @State private var batchToUndo: ImportBatch?
    @State private var alert: AppAlert?
    @State private var isExporting = false

    public init() {
        _recorder = State(initialValue: HotKeyRecorder())
    }

    /// For screenshots: a shortcut row shown mid-recording, and the login item state to draw.
    init(recording: HotKeyRecorder.Target?, opensAtLogin: Bool?) {
        _recorder = State(initialValue: HotKeyRecorder(target: recording))
        if let opensAtLogin {
            _loginItem = State(initialValue: LoginItemState(fixed: opensAtLogin))
        }
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Settings")
                .font(.system(size: 20, weight: .bold))
            general
            exportAndBackups
        }
        .padding(.top, 22)
        .padding([.horizontal, .bottom], 24)
        .frame(width: 640, alignment: .topLeading)
        .fixedSize(horizontal: false, vertical: true)
        .background(Theme.settingsBackground)
        .task(id: model.revision) { await loadBatches() }
        .onAppear { loginItem.refresh() }
        .onDisappear { recorder.stop() }
        .confirmationDialog(undoTitle, isPresented: isConfirmingUndo, presenting: batchToUndo) { batch in
            Button(undoButtonTitle(batch), role: .destructive) { undo(batch) }
            Button("Cancel", role: .cancel) {}
        }
        .alert(item: $alert) { alert in
            Alert(title: Text(alert.title), message: Text(alert.message), dismissButton: .default(Text("OK")))
        }
    }

    // MARK: General

    private var general: some View {
        @Bindable var settings = settings
        return VStack(alignment: .leading, spacing: 6) {
            SettingsSection(title: "General") {
                SettingsRow("Open MyTime at login") {
                    if loginItem.needsApproval {
                        Button("Allow in System Settings") { SMAppService.openSystemSettingsLoginItems() }
                            .buttonStyle(.link)
                    }
                } accessory: {
                    Toggle("Open MyTime at login", isOn: loginBinding)
                        .toggleStyle(.checkbox)
                        .labelsHidden()
                }
                SettingsRow("Menu bar shows") {
                    Picker("Menu bar shows", selection: $settings.menuBarDisplay) {
                        Text("Latest timer and its time").tag(AppSettings.MenuBarDisplay.nameAndTime)
                        Text("Time only").tag(AppSettings.MenuBarDisplay.timeOnly)
                        Text("Icon only").tag(AppSettings.MenuBarDisplay.iconOnly)
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .fixedSize()
                }
                SettingsRow("Show seconds in the menu bar") {
                    Toggle("Show seconds in the menu bar", isOn: $settings.menuBarShowsSeconds)
                        .toggleStyle(.checkbox)
                        .labelsHidden()
                        // With only the icon shown there is no time to add seconds to.
                        .disabled(settings.menuBarDisplay == .iconOnly)
                }
                hotKeyRow("Open the panel from anywhere", target: .panel, hotKey: $settings.panelHotKey,
                          other: settings.stopAllHotKey, refused: settings.panelHotKeyRefused)
                hotKeyRow("Stop all timers", target: .stopAll, hotKey: $settings.stopAllHotKey,
                          other: settings.panelHotKey, refused: settings.stopAllHotKeyRefused)
            }
            Text("With the panel open, keys 1 to 9 toggle a type and Esc closes it.")
                .font(.system(size: 12))
                .foregroundStyle(Theme.secondaryText)
        }
    }

    private func hotKeyRow(_ title: String, target: HotKeyRecorder.Target, hotKey: Binding<HotKey?>,
                           other: HotKey?, refused: Bool) -> some View {
        SettingsRow(title) {
            if refused, hotKey.wrappedValue != nil, recorder.target != target {
                Text("Couldn’t register this shortcut. Another app may be using it.")
                    .foregroundStyle(Theme.destructive)
            }
        } accessory: {
            HStack(spacing: 10) {
                if recorder.target == target {
                    Text("Type a shortcut")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.accent)
                    Button("Cancel") { recorder.stop() }
                } else {
                    if let key = hotKey.wrappedValue {
                        KeyCaps(parts: key.displayParts)
                    } else {
                        Text("no shortcut")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.secondaryText)
                    }
                    Button("Record…") {
                        recorder.start(target, settings: settings) { recorded in
                            guard !recorded.hasSameKeys(as: other) else { return false }
                            hotKey.wrappedValue = recorded
                            return true
                        }
                    }
                    .accessibilityLabel("Record shortcut for \(title)")
                    if hotKey.wrappedValue != nil {
                        Button("Clear") { hotKey.wrappedValue = nil }
                            .accessibilityLabel("Clear shortcut for \(title)")
                    }
                }
            }
        }
    }

    private var loginBinding: Binding<Bool> {
        Binding {
            loginItem.isOn
        } set: { on in
            if let error = loginItem.set(on) {
                alert = AppAlert(title: on ? "MyTime can’t open at login" : "MyTime can’t stop opening at login",
                                 error: error)
            }
        }
    }

    // MARK: Export and backups

    private var exportAndBackups: some View {
        let format = SettingsFormat(calendar: model.calendar)
        let now = model.now()
        return VStack(alignment: .leading, spacing: 6) {
            SettingsSection(title: "Export and backups") {
                SettingsRow("Keep a CSV copy up to date") {
                    Toggle("Keep a CSV copy up to date", isOn: autoExportBinding)
                        .toggleStyle(.checkbox)
                        .labelsHidden()
                }
                SettingsRow("Folder") {
                    folderDetail(format: format, now: now)
                } accessory: {
                    Button("Choose…") { _ = chooseFolder() }
                        .accessibilityLabel("Choose folder for the CSV copy")
                }
                SettingsRow("Daily database backup") {
                    backupDetail(format: format, now: now)
                } accessory: {
                    @Bindable var settings = settings
                    Picker("Daily database backup", selection: $settings.backupKeepCount) {
                        ForEach(AppSettings.backupKeepChoices, id: \.self) { Text("Keep \($0)").tag($0) }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .fixedSize()
                }
                ForEach(batches.reversed()) { batch in
                    SettingsRow("aTimeLogger import") {
                        Text(format.batchSummary(batch))
                    } accessory: {
                        Button("Undo import…") { batchToUndo = batch }
                            .foregroundStyle(Theme.destructive)
                    }
                }
            }
            HStack(spacing: 10) {
                Button("Export CSV now…") { exportNow() }
                    .disabled(isExporting)
                Button("Import CSV…") { actions.chooseImportFile() }
                Button("Show database in Finder") { actions.showDatabaseInFinder() }
                Spacer(minLength: 0)
                Button("Quit MyTime") { actions.quit() }
            }
            .controlSize(.large)
            .padding(.top, 6)
        }
    }

    @ViewBuilder
    private func folderDetail(format: SettingsFormat, now: Date) -> some View {
        if let path = settings.autoExportFolderPath {
            let shown = SettingsFormat.displayPath(path)
            if settings.autoExportEnabled, let error = settings.autoExportLastError {
                Text("\(shown) · \(Text(error).foregroundStyle(Theme.destructive))")
            } else if let written = settings.autoExportLastWritten {
                Text("\(shown) · last written \(format.moment(written, now: now))")
            } else {
                Text(shown)
            }
        } else {
            Text("No folder chosen")
        }
    }

    @ViewBuilder
    private func backupDetail(format: SettingsFormat, now: Date) -> some View {
        let last = settings.lastBackup.map { "Last backup \(format.moment($0, now: now))" }
        if let error = settings.backupLastError {
            // The whole message: some say what to move or rename, and a cut would hide it.
            Group {
                if let last {
                    Text("\(last) · \(Text(error).foregroundStyle(Theme.destructive))")
                } else {
                    Text(error).foregroundStyle(Theme.destructive)
                }
            }
            .lineLimit(nil)
            .fixedSize(horizontal: false, vertical: true)
        } else if let last {
            Text(last)
        }
    }

    private var autoExportBinding: Binding<Bool> {
        Binding {
            settings.autoExportEnabled
        } set: { on in
            // Turning it on with nowhere to write asks for the folder first.
            if on, settings.autoExportBookmark == nil, !chooseFolder() { return }
            settings.autoExportEnabled = on
        }
    }

    /// Returns whether a folder was chosen.
    private func chooseFolder() -> Bool {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        if let path = settings.autoExportFolderPath { panel.directoryURL = URL(fileURLWithPath: path, isDirectory: true) }
        guard panel.runModal() == .OK, let folder = panel.url else { return false }
        do {
            let bookmark = try BookmarkFolderAccess().makeBookmark(for: folder)
            settings.autoExportLastError = nil
            settings.autoExportFolderPath = folder.path(percentEncoded: false)
            settings.autoExportBookmark = bookmark
            return true
        } catch {
            alert = AppAlert(title: "MyTime can’t use that folder", error: error)
            return false
        }
    }

    private func exportNow() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = CSVAutoExporter.fileName
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        isExporting = true
        let now = model.now()
        Task {
            defer { isExporting = false }
            do {
                let (entries, types) = try await CSVAutoExporter.snapshot(of: model.store)
                try await CSVAutoExporter.write(entries: entries, types: types, timeZone: .current, now: now, to: url)
            } catch {
                alert = AppAlert(title: "The CSV file couldn’t be saved", error: error)
            }
        }
    }

    // MARK: Imports

    private func loadBatches() async {
        do {
            batches = try await model.store.importBatches().filter { $0.source == "atimelogger" }
        } catch {
            alert = AppAlert(error: error)
        }
    }

    private var isConfirmingUndo: Binding<Bool> {
        Binding { batchToUndo != nil } set: { if !$0 { batchToUndo = nil } }
    }

    private var undoTitle: String {
        guard let batch = batchToUndo else { return "" }
        let entries = batch.entryCount == 1 ? "1 entry" : "\(SettingsFormat(calendar: model.calendar).count(batch.entryCount)) entries"
        return "Remove the \(entries) from this import?"
    }

    private func undoButtonTitle(_ batch: ImportBatch) -> String {
        batch.entryCount == 1 ? "Remove 1 Entry" : "Remove \(SettingsFormat(calendar: model.calendar).count(batch.entryCount)) Entries"
    }

    private func undo(_ batch: ImportBatch) {
        Task {
            do {
                try await model.store.undoImport(batchID: batch.id)
            } catch {
                alert = AppAlert(title: "The import couldn’t be undone", error: error)
            }
        }
    }
}

/// Whether MyTime is registered to open at login, read from the system each time the window opens.
@MainActor
struct LoginItemState {
    private(set) var isOn = false
    private(set) var needsApproval = false
    /// Screenshots show a fixed state instead of asking the system.
    private var fixed: Bool?

    init() {}

    init(fixed: Bool) {
        self.fixed = fixed
        isOn = fixed
    }

    mutating func refresh() {
        guard fixed == nil else { return }
        let status = SMAppService.mainApp.status
        isOn = status == .enabled || status == .requiresApproval
        needsApproval = status == .requiresApproval
    }

    /// Returns the error if the system refused.
    mutating func set(_ on: Bool) -> (any Error)? {
        guard fixed == nil else { return nil }
        defer { refresh() }
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            return nil
        } catch {
            return error
        }
    }
}
