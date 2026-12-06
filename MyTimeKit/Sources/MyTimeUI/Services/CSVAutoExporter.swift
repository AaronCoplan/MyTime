import Foundation
import MyTimeCore
import Observation

/// Keeps `mytime.csv` in the user's chosen folder up to date. A burst of changes (a timer
/// started, an entry edited a few times) becomes one write once things have been quiet for
/// `delay`. It also writes when the option is turned on, when a folder is picked, and at start.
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
    private var pending: Task<Void, Never>?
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

    func stop() {
        isRunning = false
        changesTask?.cancel()
        changesTask = nil
        pending?.cancel()
        pending = nil
    }

    /// Writes the file now if the option is on and a folder is set, after any export in progress.
    func exportNow() async {
        let previous = lastExport
        let export = Task { [weak self] in
            await previous?.value
            await self?.export()
        }
        lastExport = export
        await export.value
    }

    // MARK: Private

    private func scheduleExport() {
        guard settings.autoExportEnabled else { return }
        pending?.cancel()
        pending = Task { [weak self, delay] in
            do { try await Task.sleep(for: delay) } catch { return }
            await self?.exportNow()
        }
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
            pending?.cancel()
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
