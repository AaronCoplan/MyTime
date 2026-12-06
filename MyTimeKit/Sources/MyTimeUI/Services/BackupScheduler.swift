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

    /// Why the most recent run failed, if it did.
    private(set) var lastError: (any Error)?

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

    func stop() {
        loop?.cancel()
        loop = nil
    }

    /// One rotation with the keep count as it is now, so a changed setting applies at the next run.
    @discardableResult
    func runOnce() async -> BackupRotation.Outcome? {
        let now = clock()
        do {
            let outcome = try await BackupRotation.run(store: store, directory: directory, keep: settings.backupKeepCount,
                                                       now: now, calendar: calendar)
            if outcome.created != nil { settings.lastBackup = now }
            lastError = nil
            return outcome
        } catch {
            lastError = error
            Self.log.error("Backup failed: \(String(describing: error), privacy: .public)")
            return nil
        }
    }
}
