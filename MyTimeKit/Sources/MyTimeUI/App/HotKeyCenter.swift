import AppKit
import Carbon.HIToolbox

/// Registers system-wide keyboard shortcuts through Carbon's hot key API, which works inside the
/// sandbox and needs no accessibility permission.
@MainActor
final class HotKeyCenter {
    enum Slot: UInt32, CaseIterable {
        case panel = 1
        case stopAll = 2
    }

    private static let signature: OSType = 0x4D79_5469 // "MyTi"

    private var references: [Slot: EventHotKeyRef] = [:]
    private var actions: [Slot: () -> Void] = [:]
    private var handler: EventHandlerRef?

    init() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        // The center lives as long as the app, so an unretained pointer is safe here.
        let context = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                           EventParamType(typeEventHotKeyID), nil,
                                           MemoryLayout<EventHotKeyID>.size, nil, &id)
            guard status == noErr else { return status }
            let center = Unmanaged<HotKeyCenter>.fromOpaque(context).takeUnretainedValue()
            let slot = id.id
            // Carbon delivers hot key events on the main thread.
            MainActor.assumeIsolated { center.fire(slot) }
            return noErr
        }, 1, &spec, context, &handler)
    }

    /// Replaces the shortcut for `slot`. Passing `nil` removes it. Returns false when the system
    /// refuses the combination, for example because another app already holds it.
    @discardableResult
    func set(_ slot: Slot, hotKey: HotKey?, action: @escaping () -> Void) -> Bool {
        if let existing = references.removeValue(forKey: slot) {
            UnregisterEventHotKey(existing)
        }
        actions[slot] = action
        guard let hotKey else { return true }

        var reference: EventHotKeyRef?
        let id = EventHotKeyID(signature: Self.signature, id: slot.rawValue)
        let status = RegisterEventHotKey(hotKey.keyCode, hotKey.carbonModifiers, id,
                                         GetApplicationEventTarget(), 0, &reference)
        guard status == noErr, let reference else {
            Log.note("hot key \(slot) refused, status \(status)")
            return false
        }
        references[slot] = reference
        Log.note("hot key \(slot) registered: \(hotKey.displayParts.joined())")
        return true
    }

    private func fire(_ rawSlot: UInt32) {
        guard let slot = Slot(rawValue: rawSlot) else { return }
        Log.note("hot key \(slot) pressed")
        actions[slot]?()
    }
}
