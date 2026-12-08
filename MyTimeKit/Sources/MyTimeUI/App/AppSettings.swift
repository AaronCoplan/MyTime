import AppKit
import Carbon.HIToolbox
import Observation

/// A global keyboard shortcut: a virtual key code plus Carbon modifier flags.
public struct HotKey: Codable, Hashable, Sendable {
    public var keyCode: UInt32
    public var carbonModifiers: UInt32
    /// What to show for the key itself, captured when the shortcut was recorded ("Space", "T").
    public var keyLabel: String

    public init(keyCode: UInt32, carbonModifiers: UInt32, keyLabel: String) {
        self.keyCode = keyCode
        self.carbonModifiers = carbonModifiers
        self.keyLabel = keyLabel
    }

    public static let defaultPanel = HotKey(keyCode: UInt32(kVK_Space),
                                            carbonModifiers: UInt32(controlKey | optionKey), keyLabel: "Space")

    /// Modifier symbols in the standard order, then the key: ["⌃", "⌥", "Space"].
    public var displayParts: [String] {
        var parts: [String] = []
        if carbonModifiers & UInt32(controlKey) != 0 { parts.append("⌃") }
        if carbonModifiers & UInt32(optionKey) != 0 { parts.append("⌥") }
        if carbonModifiers & UInt32(shiftKey) != 0 { parts.append("⇧") }
        if carbonModifiers & UInt32(cmdKey) != 0 { parts.append("⌘") }
        return parts + [keyLabel]
    }

    /// Whether `other` is the same key and modifiers. The label only describes the key, and two
    /// recordings of one combination can label it differently (under another keyboard layout).
    public func hasSameKeys(as other: HotKey?) -> Bool {
        guard let other else { return false }
        return keyCode == other.keyCode && carbonModifiers == other.carbonModifiers
    }

    public static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var result = 0
        if flags.contains(.control) { result |= controlKey }
        if flags.contains(.option) { result |= optionKey }
        if flags.contains(.shift) { result |= shiftKey }
        if flags.contains(.command) { result |= cmdKey }
        return UInt32(result)
    }
}

/// The user's preferences. Every change is written to `UserDefaults` immediately.
@MainActor
@Observable
public final class AppSettings {
    public enum MenuBarDisplay: String, CaseIterable, Sendable {
        case nameAndTime, timeOnly, iconOnly
    }

    public static let backupKeepChoices = [14, 30, 90]

    public var menuBarDisplay: MenuBarDisplay { didSet { defaults.set(menuBarDisplay.rawValue, forKey: Key.menuBarDisplay) } }
    /// The menu bar's time counts seconds too: "0:42:10" rather than "0:42". Off unless chosen.
    public var menuBarShowsSeconds: Bool { didSet { defaults.set(menuBarShowsSeconds, forKey: Key.menuBarShowsSeconds) } }
    /// Opens the panel from anywhere. `nil` means no shortcut.
    public var panelHotKey: HotKey? { didSet { store(panelHotKey, Key.panelHotKey) } }
    public var stopAllHotKey: HotKey? { didSet { store(stopAllHotKey, Key.stopAllHotKey) } }

    public var autoExportEnabled: Bool { didSet { defaults.set(autoExportEnabled, forKey: Key.autoExportEnabled) } }
    /// Security-scoped bookmark for the folder the CSV copy is written to.
    public var autoExportBookmark: Data? { didSet { defaults.set(autoExportBookmark, forKey: Key.autoExportBookmark) } }
    /// The folder's path, for display only.
    public var autoExportFolderPath: String? { didSet { defaults.set(autoExportFolderPath, forKey: Key.autoExportFolderPath) } }
    public var autoExportLastWritten: Date? { didSet { defaults.set(autoExportLastWritten, forKey: Key.autoExportLastWritten) } }
    public var autoExportLastError: String? { didSet { defaults.set(autoExportLastError, forKey: Key.autoExportLastError) } }

    public var backupKeepCount: Int { didSet { defaults.set(backupKeepCount, forKey: Key.backupKeepCount) } }
    public var lastBackup: Date? { didSet { defaults.set(lastBackup, forKey: Key.lastBackup) } }
    /// Why the most recent backup failed; nil once one succeeds.
    public var backupLastError: String? { didSet { defaults.set(backupLastError, forKey: Key.backupLastError) } }

    // Not preferences: the state of the shortcuts in this run, kept here so the shell and the
    // Settings window can share it. Never written to `UserDefaults`.

    /// True while Settings records a shortcut. Both shortcuts are unregistered meanwhile, so the
    /// combination being typed reaches the recorder instead of opening the panel or stopping timers.
    public internal(set) var isRecordingHotKey = false
    /// The system refused to register the shortcut, for example because another app holds it.
    public internal(set) var panelHotKeyRefused = false
    public internal(set) var stopAllHotKeyRefused = false

    @ObservationIgnored private let defaults: UserDefaults

    public init(defaults: UserDefaults) {
        self.defaults = defaults
        menuBarDisplay = defaults.string(forKey: Key.menuBarDisplay).flatMap(MenuBarDisplay.init) ?? .nameAndTime
        menuBarShowsSeconds = defaults.bool(forKey: Key.menuBarShowsSeconds)
        // Absent means "never chosen", which gets the default; cleared is stored as empty data.
        panelHotKey = defaults.object(forKey: Key.panelHotKey) == nil ? .defaultPanel : Self.load(defaults, Key.panelHotKey)
        stopAllHotKey = Self.load(defaults, Key.stopAllHotKey)
        autoExportEnabled = defaults.bool(forKey: Key.autoExportEnabled)
        autoExportBookmark = defaults.data(forKey: Key.autoExportBookmark)
        autoExportFolderPath = defaults.string(forKey: Key.autoExportFolderPath)
        autoExportLastWritten = defaults.object(forKey: Key.autoExportLastWritten) as? Date
        autoExportLastError = defaults.string(forKey: Key.autoExportLastError)
        let keep = defaults.integer(forKey: Key.backupKeepCount)
        backupKeepCount = Self.backupKeepChoices.contains(keep) ? keep : 14
        lastBackup = defaults.object(forKey: Key.lastBackup) as? Date
        backupLastError = defaults.string(forKey: Key.backupLastError)
    }

    private func store(_ hotKey: HotKey?, _ key: String) {
        defaults.set(hotKey.flatMap { try? JSONEncoder().encode($0) } ?? Data(), forKey: key)
    }

    private static func load(_ defaults: UserDefaults, _ key: String) -> HotKey? {
        guard let data = defaults.data(forKey: key), !data.isEmpty else { return nil }
        return try? JSONDecoder().decode(HotKey.self, from: data)
    }

    private enum Key {
        static let menuBarDisplay = "menuBarDisplay"
        static let menuBarShowsSeconds = "menuBarShowsSeconds"
        static let panelHotKey = "panelHotKey"
        static let stopAllHotKey = "stopAllHotKey"
        static let autoExportEnabled = "autoExportEnabled"
        static let autoExportBookmark = "autoExportBookmark"
        static let autoExportFolderPath = "autoExportFolderPath"
        static let autoExportLastWritten = "autoExportLastWritten"
        static let autoExportLastError = "autoExportLastError"
        static let backupKeepCount = "backupKeepCount"
        static let lastBackup = "lastBackup"
        static let backupLastError = "backupLastError"
    }
}
