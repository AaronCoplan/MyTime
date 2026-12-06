import AppKit
import Carbon.HIToolbox
import Foundation
import MyTimeCore
import Testing
@testable import MyTimeUI

@Suite struct SettingsFormatTests {
    let calendar = gregorian("America/New_York")
    var format: SettingsFormat { SettingsFormat(calendar: calendar, locale: Locale(identifier: "en_US")) }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    @Test func momentsReadRelativeToNow() {
        let now = date(2026, 12, 6, 15, 14)
        #expect(format.moment(date(2026, 12, 6, 9, 2), now: now) == "today, 9:02\u{202F}AM")
        #expect(format.moment(date(2026, 12, 5, 23, 59), now: now) == "yesterday, 11:59\u{202F}PM")
        #expect(format.moment(date(2026, 12, 1, 15, 14), now: now) == "Dec 1, 3:14\u{202F}PM")
        #expect(format.moment(date(2025, 12, 6, 8, 0), now: now) == "Dec 6, 2025, 8:00\u{202F}AM")
    }

    @Test func batchSummary() {
        let batch = ImportBatch(source: "atimelogger", fileName: "report.csv", fileSHA256: "x",
                                importedAt: date(2026, 12, 6, 10, 0), entryCount: 2468)
        #expect(format.batchSummary(batch) == "Dec 6, 2026 · 2,468 entries · report.csv")
        var single = batch
        single.entryCount = 1
        #expect(format.batchSummary(single) == "Dec 6, 2026 · 1 entry · report.csv")
    }

    @Test func pathsUnderHomeAreShortened() {
        #expect(SettingsFormat.displayPath("/Users/me/Documents/MyTime", home: "/Users/me") == "~/Documents/MyTime")
        #expect(SettingsFormat.displayPath("/Users/me", home: "/Users/me/") == "~")
        #expect(SettingsFormat.displayPath("/Users/meadow/x", home: "/Users/me") == "/Users/meadow/x")
        #expect(SettingsFormat.displayPath("/Volumes/Backup", home: "/Users/me") == "/Volumes/Backup")
    }
}

@Suite struct HotKeyCaptureTests {
    @Test func escapeAloneCancels() {
        #expect(HotKeyCapture.interpret(keyCode: UInt16(kVK_Escape), modifiers: [], character: "\u{1B}") == .cancel)
    }

    @Test func aKeyNeedsControlOptionOrCommand() {
        #expect(HotKeyCapture.interpret(keyCode: UInt16(kVK_ANSI_T), modifiers: [], character: "t") == .ignore)
        #expect(HotKeyCapture.interpret(keyCode: UInt16(kVK_ANSI_T), modifiers: .shift, character: "t") == .ignore)
        #expect(HotKeyCapture.interpret(keyCode: UInt16(kVK_Escape), modifiers: .shift, character: nil) == .ignore)
    }

    @Test func recordsModifiersAndAReadableKey() {
        let result = HotKeyCapture.interpret(keyCode: UInt16(kVK_ANSI_T), modifiers: [.control, .option, .capsLock],
                                             character: "t")
        #expect(result == .record(HotKey(keyCode: UInt32(kVK_ANSI_T), carbonModifiers: UInt32(controlKey | optionKey),
                                         keyLabel: "T")))

        let space = HotKeyCapture.interpret(keyCode: UInt16(kVK_Space), modifiers: [.command, .shift], character: " ")
        guard case .record(let hotKey) = space else {
            Issue.record("expected a shortcut")
            return
        }
        #expect(hotKey.displayParts == ["⇧", "⌘", "Space"])
    }

    @Test func namedKeys() {
        #expect(HotKeyCapture.keyLabel(keyCode: UInt16(kVK_F5), character: nil) == "F5")
        #expect(HotKeyCapture.keyLabel(keyCode: UInt16(kVK_Return), character: "\r") == "Return")
        #expect(HotKeyCapture.keyLabel(keyCode: UInt16(kVK_LeftArrow), character: "\u{F702}") == "←")
        #expect(HotKeyCapture.keyLabel(keyCode: UInt16(kVK_ANSI_1), character: "1") == "1")
        #expect(HotKeyCapture.keyLabel(keyCode: 0x7F, character: "") == nil)
    }
}

@Suite struct HotKeySameKeysTests {
    @Test func theLabelDoesNotMakeTwoShortcutsDifferent() {
        let qwerty = HotKey(keyCode: UInt32(kVK_ANSI_Y), carbonModifiers: UInt32(controlKey | optionKey), keyLabel: "Y")
        let qwertz = HotKey(keyCode: UInt32(kVK_ANSI_Y), carbonModifiers: UInt32(controlKey | optionKey), keyLabel: "Z")
        #expect(qwerty.hasSameKeys(as: qwertz))
        #expect(!qwerty.hasSameKeys(as: nil))
        var shifted = qwerty
        shifted.carbonModifiers |= UInt32(shiftKey)
        #expect(!qwerty.hasSameKeys(as: shifted))
    }
}

@MainActor
@Suite struct HotKeyRecorderTests {
    @Test func recordingTakesTheShortcutsAwayUntilItEnds() {
        let settings = makeTestSettings()
        let recorder = HotKeyRecorder()
        recorder.start(.panel, settings: settings) { _ in true }
        #expect(settings.isRecordingHotKey)
        #expect(recorder.target == .panel)
        // Starting the other row ends the first recording and begins a new one.
        recorder.start(.stopAll, settings: settings) { _ in true }
        #expect(settings.isRecordingHotKey)
        recorder.stop()
        #expect(!settings.isRecordingHotKey)
        #expect(recorder.target == nil)
        // Stopping again (the view going away after Esc, say) changes nothing.
        recorder.stop()
        #expect(!settings.isRecordingHotKey)
    }
}
