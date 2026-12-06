import Foundation
import MyTimeCore
import os

/// Writes the daily database backup: once at start, then every `interval`. Rotation skips the day
/// when its backup already exists, so checking often costs nothing and a Mac that slept through
/// midnight still gets its backup soon after it wakes.
@MainActor
final class BackupScheduler {
    private let store: Store
    private let directory: URL
    private let settings: AppSettings
    private let calendar: Calendar
    private let interval: Duration
    private let clock: @MainActor () -> Date
    private var loop: Task<Void, Never>?
    private static let log = Logger(subsystem: "MyTime", category: "backup")

    init(store: Store, directory: URL, settings: AppSettings, calendar: Calendar, interval: Duration = .seconds(3600),
         clock: @escaping @MainActor () -> Date) {
        self.store = store
        self.directory = directory
        self.settings = settings
        self.calendar = calendar
        self.interval = interval
        self.clock = clock
    }

    func start() {
        guard loop == nil else { return }
        Self.removeLeftoverPartials(in: directory)
        loop = Task { [weak self, interval] in
            while !Task.isCancelled {
                do {
                    guard let scheduler = self else { return }
                    await scheduler.runOnce()
                }
                do { try await Task.sleep(for: interval) } catch { return }
            }
        }
    }

    /// One rotation with the keep count as it is now, so a changed setting applies at the next run.
    @discardableResult
    func runOnce() async -> BackupRotation.Outcome? {
        let now = clock()
        do {
            let outcome = try await BackupRotation.run(store: store, directory: directory, keep: settings.backupKeepCount,
                                                       now: now, calendar: calendar)
            if outcome.created != nil { settings.lastBackup = now }
            if settings.backupLastError != nil { settings.backupLastError = nil }
            return outcome
        } catch {
            // Shown in Settings, like a failed export. Errors that carry their own words keep them.
            let message = AppAlert(error: error).message
            if settings.backupLastError != message { settings.backupLastError = message }
            Self.log.error("Backup failed: \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    /// A backup is written beside its final name as `.mytime-….partial` (SQLite may add a
    /// `-journal` beside that) and moved into place when complete. If the app quit or crashed
    /// in between, the partial copy stayed behind, hidden, at the size of the whole database.
    /// Only this copy of the app writes backups here, so at start any such file is a leftover.
    static func removeLeftoverPartials(in directory: URL) {
        let fileManager = FileManager.default
        guard let names = try? fileManager.contentsOfDirectory(atPath: directory.path(percentEncoded: false)) else { return }
        for name in names where isLeftoverPartial(name) {
            let url = directory.appending(path: name, directoryHint: .notDirectory)
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
            try? fileManager.removeItem(at: url)
        }
    }

    static func isLeftoverPartial(_ name: String) -> Bool {
        name.hasPrefix(".mytime-") && name.contains(".sqlite.") && name.contains(".partial")
    }
}
