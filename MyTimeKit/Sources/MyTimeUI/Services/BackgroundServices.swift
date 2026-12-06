import Foundation
import MyTimeCore

/// Work the app does on its own while it runs: the daily database backup and keeping the CSV
/// copy up to date.
@MainActor
final class BackgroundServices {
    let backups: BackupScheduler
    let exporter: CSVAutoExporter

    init(model: AppModel, settings: AppSettings, environment: AppEnvironment) {
        backups = BackupScheduler(store: model.store, directory: environment.backupsDirectory, settings: settings,
                                  calendar: model.calendar, clock: { model.now() })
        exporter = CSVAutoExporter(store: model.store, settings: settings, folderAccess: BookmarkFolderAccess(),
                                   delay: .seconds(60), clock: { model.now() })
    }

    func start() {
        backups.start()
        exporter.start()
    }
}
