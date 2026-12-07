import AppKit
import Carbon.HIToolbox
import Observation

/// What a key press means while a shortcut is being recorded.
enum HotKeyCapture: Equatable {
    case cancel
    /// Not usable as a global shortcut; keep waiting.
    case ignore
    case record(HotKey)

    /// A global shortcut needs Control, Option or Command, so a plain key or Shift alone is ignored.
    /// Esc without modifiers cancels.
    static func interpret(keyCode: UInt16, modifiers: NSEvent.ModifierFlags, character: String?) -> HotKeyCapture {
        let modifiers = modifiers.intersection([.control, .option, .shift, .command])
        if Int(keyCode) == kVK_Escape && modifiers.isEmpty { return .cancel }
        guard !modifiers.isDisjoint(with: [.control, .option, .command]) else { return .ignore }
        guard let label = keyLabel(keyCode: keyCode, character: character) else { return .ignore }
        return .record(HotKey(keyCode: UInt32(keyCode), carbonModifiers: HotKey.carbonModifiers(from: modifiers),
                              keyLabel: label))
    }

    /// The name shown on the key cap: a word or symbol for keys that type nothing visible, otherwise
    /// the character the key types without modifiers, upper-cased. `nil` when there is nothing to show.
    static func keyLabel(keyCode: UInt16, character: String?) -> String? {
        if let name = namedKeys[Int(keyCode)] { return name }
        guard let character = character?.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters)),
              !character.isEmpty else { return nil }
        return character.uppercased()
    }

    private static let namedKeys: [Int: String] = {
        var names: [Int: String] = [
            kVK_Space: "Space", kVK_Return: "Return", kVK_ANSI_KeypadEnter: "Enter", kVK_Tab: "Tab",
            kVK_Delete: "Delete", kVK_ForwardDelete: "⌦", kVK_Escape: "Esc",
            kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
            kVK_Home: "Home", kVK_End: "End", kVK_PageUp: "Page Up", kVK_PageDown: "Page Down",
        ]
        let functionKeys = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
                            kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20]
        for (index, code) in functionKeys.enumerated() { names[code] = "F\(index + 1)" }
        return names
    }()

    /// The character `keyCode` types with no modifiers in the current keyboard layout, so ⌥T shows
    /// "T" rather than "†" and ⇧1 shows "1" rather than "!".
    @MainActor
    static func unmodifiedCharacter(keyCode: UInt16) -> String? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let layoutData = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        var deadKeyState: UInt32 = 0
        var characters = [UniChar](repeating: 0, count: 4)
        var length = 0
        let status = layoutData.withUnsafeBytes { buffer -> OSStatus in
            guard let base = buffer.baseAddress else { return OSStatus(paramErr) }
            return UCKeyTranslate(base.assumingMemoryBound(to: UCKeyboardLayout.self), keyCode,
                                  UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                                  OptionBits(kUCKeyTranslateNoDeadKeysBit), &deadKeyState,
                                  characters.count, &length, &characters)
        }
        guard status == noErr, length > 0 else { return nil }
        return String(utf16CodeUnits: characters, count: length)
    }
}

/// Records one shortcut at a time from key presses in the app's own windows.
@MainActor
@Observable
final class HotKeyRecorder {
    enum Target: Hashable { case panel, stopAll }

    private(set) var target: Target?
    @ObservationIgnored private var monitor: Any?
    @ObservationIgnored private var windowObservers: [any NSObjectProtocol] = []
    @ObservationIgnored private var onRecord: ((HotKey) -> Bool)?
    /// Told while recording, so the shell takes the global shortcuts away until it ends.
    @ObservationIgnored private var settings: AppSettings?

    init(target: Target? = nil) {
        self.target = target
    }

    /// `onRecord` returns false to refuse a shortcut (one already used elsewhere) and keep listening.
    func start(_ target: Target, settings: AppSettings, onRecord: @escaping (HotKey) -> Bool) {
        stop()
        self.target = target
        self.onRecord = onRecord
        self.settings = settings
        settings.isRecordingHotKey = true
        // Only keys typed in the window that is recording count; the panel and the main window
        // keep working, and leaving or closing the window ends the recording.
        let window = NSApp?.keyWindow
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.window === window else { return event }
            MainActor.assumeIsolated {
                self?.handle(event)
            }
            // Swallow the key, so nothing else in the window reacts to it.
            return nil
        }
        if let window {
            windowObservers = [NSWindow.didResignKeyNotification, NSWindow.willCloseNotification].map { name in
                NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.stop() }
                }
            }
        }
    }

    /// Ends the recording, however it ends: a key captured, Esc, Cancel, the window losing focus
    /// or closing, or the view going away.
    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        for observer in windowObservers { NotificationCenter.default.removeObserver(observer) }
        windowObservers = []
        onRecord = nil
        target = nil
        settings?.isRecordingHotKey = false
        settings = nil
    }

    private func handle(_ event: NSEvent) {
        let character = HotKeyCapture.unmodifiedCharacter(keyCode: event.keyCode) ?? event.charactersIgnoringModifiers
        switch HotKeyCapture.interpret(keyCode: event.keyCode, modifiers: event.modifierFlags, character: character) {
        case .cancel:
            stop()
        case .ignore:
            NSSound.beep()
        case .record(let hotKey):
            if onRecord?(hotKey) == true {
                stop()
            } else {
                NSSound.beep()
            }
        }
    }
}
