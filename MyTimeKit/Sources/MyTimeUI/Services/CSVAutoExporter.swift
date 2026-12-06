import Foundation
import MyTimeCore
import Observation

/// Keeps `mytime.csv` in the user's chosen folder up to date. The first change the file does not
/// yet contain schedules a write `delay` later, and changes inside that window ride along with
/// it, so a burst of changes becomes one write and steady activity still gets a write at least
/// every `delay`. It also writes when the option is turned on, when a folder is picked, at start,
/// and before the app quits.
@MainActor
final class CSVAutoExporter {
    nonisolated static let fileName = "mytime.csv"

    private let store: Store
    private let settings: AppSettings
    private let folderAccess: any ExportFolderAccess
    private let delay: Duration
    /// Nil means the Mac's time zone at the moment of each export.
    private let timeZone: TimeZone?
    private let clock: @MainActor () -> Date

    private var changesTask: Task<Void, Never>?
    /// The scheduled write, from the first unwritten change until it starts writing.
    private var pending: Task<Void, Never>?
    /// Tells a cancelled scheduled write from the current one.
    private var pendingGeneration = 0
    /// Exports started and not yet finished.
    private var exportsInFlight = 0
    /// The most recent export. Each export waits for the one before it, so an older snapshot of
    /// the data can never land on top of a newer one.
    private var lastExport: Task<Void, Never>?
    private var seenEnabled = false
    private var seenBookmark: Data?
    private var isRunning = false
    /// Files written so far.
    private(set) var writeCount = 0

    init(store: Store, settings: AppSettings, folderAccess: any ExportFolderAccess, delay: Duration,
         timeZone: TimeZone? = nil, clock: @escaping @MainActor () -> Date) {
        self.store = store
        self.settings = settings
        self.folderAccess = folderAccess
        self.delay = delay
        self.timeZone = timeZone
        self.clock = clock
    }

    func start() {
        guard !isRunning else { return }
        isRunning = true
        seenEnabled = settings.autoExportEnabled
        seenBookmark = settings.autoExportBookmark
        observeSettings()
        let changes = store.changes()
        changesTask = Task { [weak self] in
            for await _ in changes {
                self?.scheduleExport()
            }
        }
        if settings.autoExportEnabled {
            Task { await exportNow() }
        }
    }

    /// A change is waiting for its write, or a write is under way.
    var hasUnwrittenChanges: Bool { pending != nil || exportsInFlight > 0 }

    /// Writes now whatever is waiting, and waits for any write under way.
    func flush() async {
        if pending != nil {
            cancelPending()
            await exportNow()
        } else {
            await lastExport?.value
        }
    }

    /// For quitting: `flush`, but no longer than `timeout`. Returns whether everything was written.
    func finishWrites(within timeout: Duration) async -> Bool {
        let (outcome, report) = AsyncStream.makeStream(of: Bool.self)
        // Left to finish on its own if the deadline comes first; quitting ends it anyway.
        Task {
            await flush()
            report.yield(true)
        }
        let deadline = Task {
            try? await Task.sleep(for: timeout)
            report.yield(false)
        }
        var finished = false
        for await value in outcome {
            finished = value
            break
        }
        deadline.cancel()
        return finished
    }

    /// Writes the file now if the option is on and a folder is set, after any export in progress.
    func exportNow() async {
        exportsInFlight += 1
        defer { exportsInFlight -= 1 }
        let previous = lastExport
        let export = Task { [weak self] in
            await previous?.value
            await self?.export()
        }
        lastExport = export
        await export.value
    }

    // MARK: Private

    /// Counts from the first unwritten change: a write already scheduled is not pushed back, and
    /// the data it reads when it starts includes every change made until then.
    private func scheduleExport() {
        guard settings.autoExportEnabled, pending == nil else { return }
        pendingGeneration += 1
        let generation = pendingGeneration
        pending = Task { [weak self, delay] in
            do { try await Task.sleep(for: delay) } catch { return }
            guard let self, self.pendingGeneration == generation else { return }
            // Cleared before the write reads the data, so a change from here on schedules another.
            self.pending = nil
            await self.exportNow()
        }
    }

    private func cancelPending() {
        pending?.cancel()
        pending = nil
        pendingGeneration += 1
    }

    private func observeSettings() {
        withObservationTracking {
            _ = settings.autoExportEnabled
            _ = settings.autoExportBookmark
        } onChange: { [weak self] in
            // Called before the new value is stored; read it once the change has landed.
            Task { @MainActor in self?.settingsDidChange() }
        }
    }

    private func settingsDidChange() {
        guard isRunning else { return }
        observeSettings()
        let enabled = settings.autoExportEnabled
        let bookmark = settings.autoExportBookmark
        defer {
            seenEnabled = enabled
            seenBookmark = bookmark
        }
        guard enabled else {
            cancelPending()
            return
        }
        if !seenEnabled || bookmark != seenBookmark {
            Task { await exportNow() }
        }
    }

    private func export() async {
        guard settings.autoExportEnabled, let bookmark = settings.autoExportBookmark else { return }
        let now = clock()
        do {
            let (entries, types) = try await Self.snapshot(of: store)
            let result = try await Self.write(entries: entries, types: types, timeZone: timeZone ?? .current, now: now,
                                              bookmark: bookmark, access: folderAccess)
            // Only if the user has not picked another folder in the meantime.
            if settings.autoExportBookmark == bookmark {
                if let refreshed = result.refreshed {
                    seenBookmark = refreshed
                    settings.autoExportBookmark = refreshed
                }
                // The folder may have been renamed or moved since it was picked.
                let path = result.folder.path(percentEncoded: false)
                if settings.autoExportFolderPath != path { settings.autoExportFolderPath = path }
            }
            settings.autoExportLastWritten = now
            settings.autoExportLastError = nil
            writeCount += 1
        } catch {
            settings.autoExportLastError = Self.message(for: error)
        }
    }

    /// Encoding thousands of entries and writing the file stays off the main actor.
    @concurrent
    private nonisolated static func write(entries: [Entry], types: [ActivityType], timeZone: TimeZone, now: Date,
                                          bookmark: Data, access: any ExportFolderAccess) async throws
        -> (folder: URL, refreshed: Data?)
    {
        let data = Data(MyTimeCSV.encode(entries: entries, types: types, timeZone: timeZone, now: now).utf8)
        let result = try access.withFolder(bookmark: bookmark) { folder in
            try data.write(to: folder.appending(path: fileName, directoryHint: .notDirectory), options: .atomic)
            return folder
        }
        return (result.value, result.refreshed)
    }

    /// Entries and the types they use, consistent with each other. The store reads them in two
    /// calls, so a write in between (an import undone, a type merged away) could leave an entry
    /// whose type is gone, which the CSV would name by its id. Reading entries first means only
    /// such a deletion can disagree, and reading again then sees the settled state.
    static func snapshot(of store: Store) async throws -> (entries: [Entry], types: [ActivityType]) {
        var attempt = 0
        while true {
            let entries = try await store.allEntries()
            let types = try await store.allTypes()
            let typeIDs = Set(types.map(\.id))
            attempt += 1
            if attempt == 3 || entries.allSatisfy({ typeIDs.contains($0.typeID) }) { return (entries, types) }
        }
    }

    /// A one-off export to a file the user picked in a save panel.
    @concurrent
    nonisolated static func write(entries: [Entry], types: [ActivityType], timeZone: TimeZone, now: Date,
                                  to url: URL) async throws {
        let data = Data(MyTimeCSV.encode(entries: entries, types: types, timeZone: timeZone, now: now).utf8)
        try data.write(to: url, options: .atomic)
    }

    static func message(for error: any Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }
}
