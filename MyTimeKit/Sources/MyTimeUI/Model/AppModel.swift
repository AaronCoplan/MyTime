import AppKit
import MyTimeCore
import Observation

/// A failure worth telling the user about.
public struct AppAlert: Identifiable, Equatable, Sendable {
    public let id = UUID()
    public var title: String
    public var message: String

    public init(title: String, message: String) {
        self.title = title
        self.message = message
    }

    public init(title: String = "That didn’t work", error: any Error) {
        self.title = title
        self.message = (error as? StoreError).map(Self.message(for:))
            ?? (error as? LocalizedError)?.errorDescription ?? String(describing: error)
    }
}

/// The state every screen shares: types, what is running, and today's entries. It mirrors the
/// database and reloads after every committed change, so views never write to it directly.
@MainActor
@Observable
public final class AppModel {
    public let store: Store
    public let calendar: Calendar

    /// Every type, archived ones included, in no particular order.
    public private(set) var types: [ActivityType] = []
    public private(set) var running: [Entry] = []
    /// Entries that overlap `today`.
    public private(set) var todayEntries: [Entry] = []
    public private(set) var today: DateInterval
    /// Goes up by one after every reload. Screens that hold their own query results use it as a
    /// `.task(id:)` so they refetch when anything changes.
    public private(set) var revision = 0
    public private(set) var isLoaded = false
    /// Failures not yet shown, oldest first. The app shell shows them one at a time, so none is
    /// lost when several arrive together or while another is on screen.
    public private(set) var pendingAlerts: [AppAlert] = []
    /// The failure on screen now, and whether the main window is the one showing it.
    public private(set) var shownAlert: ShownAlert?

    public struct ShownAlert: Equatable, Sendable {
        public var alert: AppAlert
        public var inMainWindow: Bool
    }

    /// The oldest failure waiting to be shown. Setting a value reports another failure; setting
    /// nil drops the oldest waiting one.
    public var alert: AppAlert? {
        get { pendingAlerts.first }
        set {
            if let newValue {
                report(newValue)
            } else if !pendingAlerts.isEmpty {
                pendingAlerts.removeFirst()
            }
        }
    }

    @ObservationIgnored private let clock: @MainActor () -> Date
    @ObservationIgnored private var observation: Task<Void, Never>?
    @ObservationIgnored private var systemObservers: [any NSObjectProtocol] = []

    public init(store: Store, calendar: Calendar = .autoupdatingCurrent,
                clock: @escaping @MainActor () -> Date = { Date() }) {
        self.store = store
        self.calendar = calendar
        self.clock = clock
        self.today = calendar.dateInterval(of: .day, for: clock()) ?? DateInterval(start: clock(), duration: 86_400)
    }

    public func now() -> Date { clock() }

    /// Loads once and then keeps reloading for as long as the model lives.
    public func start() {
        guard observation == nil else { return }
        let changes = store.changes()
        observation = Task { [weak self] in
            await self?.reload()
            for await _ in changes {
                await self?.reload()
            }
        }
        // The database did not change in these cases, but what "today" and "so far" mean did:
        // midnight passed, the Mac moved to another time zone, or it woke from sleep.
        let reload: @Sendable (Notification) -> Void = { [weak self] _ in
            Task { @MainActor in await self?.reload() }
        }
        systemObservers = [
            NotificationCenter.default.addObserver(forName: .NSCalendarDayChanged, object: nil, queue: .main, using: reload),
            NotificationCenter.default.addObserver(forName: .NSSystemTimeZoneDidChange, object: nil, queue: .main, using: reload),
            NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil,
                                                              queue: .main, using: reload),
        ]
    }

    public func reload() async {
        do {
            let day = calendar.dateInterval(of: .day, for: now()) ?? today
            let types = try await store.allTypes()
            let running = try await store.runningEntries()
            let todayEntries = try await store.entries(overlapping: day)
            self.types = types
            self.running = running
            self.todayEntries = todayEntries
            self.today = day
            revision &+= 1
            isLoaded = true
        } catch {
            report(AppAlert(error: error))
        }
    }

    // MARK: Reading

    /// Types shown in the panel, in the order that also assigns the number keys.
    public var displayTypes: [ActivityType] { types.orderedForDisplay() }

    public func type(_ id: UUID) -> ActivityType? { types.first { $0.id == id } }

    public func runningEntry(for typeID: UUID) -> Entry? { running.first { $0.typeID == typeID } }

    /// The most recently started timer. When a child and its parent started together the child
    /// wins, because it is the more specific answer to "what am I doing".
    public var latestRunning: (type: ActivityType, entry: Entry)? {
        let pairs = running.compactMap { entry in type(entry.typeID).map { (type: $0, entry: entry) } }
        return pairs.max { a, b in
            if a.entry.start != b.entry.start { return a.entry.start < b.entry.start }
            return a.type.parentID == nil && b.type.parentID != nil
        }
    }

    public func todaySummary(now: Date) -> TimeSummary {
        Totals.summary(entries: todayEntries, types: types, in: today, now: now)
    }

    // MARK: Failures

    /// Queues a failure to show. The same words as the newest one already waiting (or on screen,
    /// with nothing waiting) are not queued twice, so a failure that repeats on every reload does
    /// not pile up.
    public func report(_ failure: AppAlert) {
        let newest = pendingAlerts.last ?? shownAlert?.alert
        if let newest, newest.title == failure.title, newest.message == failure.message { return }
        pendingAlerts.append(failure)
    }

    /// Moves the oldest waiting failure on screen. Nothing happens while another is shown.
    @discardableResult
    func showNextAlert(inMainWindow: Bool) -> AppAlert? {
        guard shownAlert == nil, !pendingAlerts.isEmpty else { return nil }
        let next = pendingAlerts.removeFirst()
        shownAlert = ShownAlert(alert: next, inMainWindow: inMainWindow)
        return next
    }

    /// The failure on screen was dismissed.
    func alertDismissed() {
        shownAlert = nil
    }

    // MARK: Writing

    public func toggle(_ typeID: UUID, exclusive: Bool = false) {
        let at = now()
        perform { try await $0.toggleTimer(typeID: typeID, at: at, exclusive: exclusive) }
    }

    public func stopAll() {
        let at = now()
        perform { try await $0.stopAllTimers(at: at) }
    }

    /// Runs one store operation and reports a failure through `alert`. Views use this for writes
    /// whose result they do not need.
    public func perform(_ work: @escaping @Sendable (Store) async throws -> Void) {
        Task { await attempt(work) }
    }

    /// Like `perform`, for callers that need the result or need to know when it finished.
    @discardableResult
    public func attempt<T: Sendable>(_ work: @Sendable (Store) async throws -> T) async -> T? {
        do {
            return try await work(store)
        } catch {
            report(AppAlert(error: error))
            return nil
        }
    }
}

/// Which part of the main window is showing, and anything waiting to be presented in it.
@MainActor
@Observable
public final class Navigation {
    public enum Section: String, CaseIterable, Identifiable, Sendable {
        case history, reports, types
        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .history: "History"
            case .reports: "Reports"
            case .types: "Types"
            }
        }
    }

    public struct ImportFile: Identifiable, Equatable, Sendable {
        public let id = UUID()
        public let url: URL
        public init(url: URL) { self.url = url }
    }

    public var section: Section = .history
    /// A file the user chose to import. The main window presents the import sheet for it.
    public var importFile: ImportFile?
    /// A day inside the week History shows; nil means the current week. History reads and writes
    /// this, and anything else may set it to send the user to a particular week.
    public var historyDate: Date?
    /// The type selected on the Types screen.
    public var selectedTypeID: UUID?

    public init() {}
}

/// Things a view can ask the app shell to do. The shell fills these in at launch; the defaults do
/// nothing, which is what previews and snapshots want.
@MainActor
@Observable
public final class AppActions {
    @ObservationIgnored public var openMainWindow: (Navigation.Section?) -> Void = { _ in }
    @ObservationIgnored public var openSettings: () -> Void = {}
    @ObservationIgnored public var closePanel: () -> Void = {}
    @ObservationIgnored public var chooseImportFile: () -> Void = {}
    @ObservationIgnored public var showDatabaseInFinder: () -> Void = {}
    @ObservationIgnored public var quit: () -> Void = {}

    public init() {}
}
