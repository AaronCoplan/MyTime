import Carbon.HIToolbox
import Foundation
import MyTimeCore
import SwiftUI

extension SnapshotCatalog {
    static var settings: [SnapshotScreen] {
        [
            // A fresh install: nothing configured and no import to undo.
            SnapshotScreen("settings", prepare: { context in
                for batch in try await context.store.importBatches() {
                    try await context.store.undoImport(batchID: batch.id)
                }
            }) { $0.wrap(SettingsView(recording: nil, opensAtLogin: false)) },
            SnapshotScreen("settings-with-import", prepare: { context in
                configured(context)
            }) { $0.wrap(SettingsView(recording: nil, opensAtLogin: true)) },
            SnapshotScreen("settings-export-error", prepare: { context in
                configured(context)
                context.settings.autoExportLastError = "Choose the folder again"
            }) { $0.wrap(SettingsView(recording: nil, opensAtLogin: true)) },
            // A failed backup and a shortcut another app holds, each said on its own row.
            SnapshotScreen("settings-backup-error", prepare: { context in
                configured(context)
                let name = BackupRotation.fileName(for: context.model.now(), calendar: context.model.calendar)
                context.settings.backupLastError = BackupRotation.Failure
                    .nameTakenByNonFile(URL(fileURLWithPath: "/Backups/" + name)).errorDescription
                context.settings.panelHotKeyRefused = true
            }) { $0.wrap(SettingsView(recording: nil, opensAtLogin: true)) },
            SnapshotScreen("settings-recording", prepare: { context in
                configured(context)
            }) { $0.wrap(SettingsView(recording: .stopAll, opensAtLogin: true)) },
        ]
    }

    /// Everything set, as on a Mac that has been using MyTime for a while.
    @MainActor
    private static func configured(_ context: SnapshotContext) {
        let settings = context.settings
        let now = context.model.now()
        let calendar = context.model.calendar
        settings.autoExportEnabled = true
        settings.autoExportFolderPath = SettingsFormat.realHomeDirectory + "/Documents/MyTime"
        settings.autoExportLastWritten = now
        settings.backupKeepCount = 30
        settings.lastBackup = calendar.date(bySettingHour: 9, minute: 2, second: 0, of: now)
        settings.stopAllHotKey = HotKey(keyCode: UInt32(kVK_ANSI_S), carbonModifiers: UInt32(controlKey | optionKey | cmdKey),
                                        keyLabel: "S")
    }
}
