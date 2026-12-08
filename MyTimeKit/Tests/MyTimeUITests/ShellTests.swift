import AppKit
import Carbon.HIToolbox
import Foundation
import MyTimeCore
import Testing
@testable import MyTimeUI

@Suite struct MenuBarLabelTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private let coding = ActivityType(name: "Coding @ Work", parentID: UUID(), colorHex: "#E8892A")

    private func label(elapsed: Int, running: Int, display: AppSettings.MenuBarDisplay,
                       showsSeconds: Bool = false) -> MenuBarLabel {
        MenuBarLabel.make(latest: (coding, Entry(typeID: coding.id, start: start)), runningCount: running,
                          display: display, showsSeconds: showsSeconds,
                          now: start.addingTimeInterval(TimeInterval(elapsed)))
    }

    @Test func nothingRunningShowsOnlyTheRing() {
        let label = MenuBarLabel.make(latest: nil, runningCount: 0, display: .nameAndTime, now: start)
        #expect(label.title == "")
        #expect(label.dotHex == nil)
        #expect(label.secondsUntilChange == nil)
        #expect(label.accessibilityLabel == "MyTime, nothing running")
    }

    @Test func nameTimeAndCountOfOthers() {
        let label = label(elapsed: 42 * 60 + 10, running: 2, display: .nameAndTime)
        #expect(label.title == "Coding @ Work 0:42 +1")
        #expect(label.dotHex == "#E8892A")
        #expect(label.accessibilityLabel == "MyTime, Coding @ Work 0:42, 2 timers running")
    }

    @Test func oneTimerHasNoCount() {
        #expect(label(elapsed: 3 * 3600 + 5 * 60, running: 1, display: .nameAndTime).title == "Coding @ Work 3:05")
    }

    @Test func timeOnlyDropsTheName() {
        #expect(label(elapsed: 42 * 60, running: 3, display: .timeOnly).title == "0:42 +2")
    }

    @Test func iconOnlyKeepsTheDotAndNeverNeedsATick() {
        let label = label(elapsed: 42 * 60, running: 2, display: .iconOnly)
        #expect(label.title == "")
        #expect(label.dotHex == "#E8892A")
        #expect(label.secondsUntilChange == nil)
    }

    @Test func nextChangeIsTheNextWholeMinuteOfTheTimer() {
        #expect(label(elapsed: 42 * 60 + 10, running: 1, display: .nameAndTime).secondsUntilChange == 50)
        #expect(label(elapsed: 42 * 60, running: 1, display: .nameAndTime).secondsUntilChange == 60)
    }

    @Test func aStartInTheFutureReadsAsZero() {
        #expect(label(elapsed: -30, running: 1, display: .timeOnly).title == "0:00")
        #expect(label(elapsed: -30, running: 1, display: .timeOnly, showsSeconds: true).title == "0:00:00")
    }

    @Test func secondsAreShownWhenAskedFor() {
        let both = label(elapsed: 42 * 60 + 10, running: 2, display: .nameAndTime, showsSeconds: true)
        #expect(both.title == "Coding @ Work 0:42:10 +1")
        #expect(both.accessibilityLabel == "MyTime, Coding @ Work 0:42:10, 2 timers running")
        #expect(label(elapsed: 34, running: 1, display: .timeOnly, showsSeconds: true).title == "0:00:34")
    }

    @Test func withSecondsTheNextChangeIsTheNextSecond() {
        #expect(label(elapsed: 42 * 60 + 10, running: 1, display: .nameAndTime, showsSeconds: true).secondsUntilChange == 1)
        #expect(label(elapsed: 42 * 60, running: 1, display: .timeOnly, showsSeconds: true).secondsUntilChange == 1)
    }

    @Test func iconOnlyNeverNeedsATickEvenWithSeconds() {
        let iconOnly = label(elapsed: 42 * 60, running: 1, display: .iconOnly, showsSeconds: true)
        #expect(iconOnly.title == "")
        #expect(iconOnly.secondsUntilChange == nil)
    }

    @Test func theWaitEndsOnTheTimersOwnSecond() {
        #expect(StatusItemController.wait(forSeconds: 1, sinceStart: 34) == 1)
        #expect(StatusItemController.wait(forSeconds: 1, sinceStart: 34.25) == 0.75)
        #expect(StatusItemController.wait(forSeconds: 50, sinceStart: 2530.5) == 49.5)
        // A start in the future is checked again within the second or the minute.
        #expect(StatusItemController.wait(forSeconds: 60, sinceStart: -30.25) == 59.25)
    }
}

@Suite struct PanelPlacementTests {
    private let screen = NSRect(x: 0, y: 0, width: 1470, height: 956)
    private let size = NSSize(width: 340, height: 400)

    @Test func hangsCenteredUnderTheMenuBarItem() {
        let item = NSRect(x: 700, y: 928, width: 100, height: 24)
        let frame = PanelController.frame(size: size, under: item, on: screen, gap: 5)
        #expect(frame.midX == 750)
        #expect(frame.maxY == 923)
        #expect(frame.size == size)
    }

    @Test func staysOnScreenAtTheRightEdge() {
        let item = NSRect(x: 1400, y: 928, width: 60, height: 24)
        let frame = PanelController.frame(size: size, under: item, on: screen, gap: 5)
        #expect(frame.maxX == 1462)
    }

    @Test func staysOnScreenAtTheLeftEdge() {
        let item = NSRect(x: 0, y: 928, width: 40, height: 24)
        #expect(PanelController.frame(size: size, under: item, on: screen, gap: 5).minX == 8)
    }

    @Test func anItemAboveTheScreenStillGivesAVisiblePanel() {
        // With the menu bar hidden by a full-screen app the item sits above the visible area.
        let item = NSRect(x: 700, y: 980, width: 100, height: 24)
        let frame = PanelController.frame(size: size, under: item, on: screen, gap: 5)
        #expect(frame.maxY == 951)
        #expect(frame.minY >= 0)
    }

    @Test func aPanelTallerThanTheScreenKeepsItsTopVisible() {
        let item = NSRect(x: 700, y: 928, width: 100, height: 24)
        let tall = NSSize(width: 340, height: 2000)
        #expect(PanelController.frame(size: tall, under: item, on: screen, gap: 5).maxY == 951)
    }

    @Test func numberKeysMapToPositions() {
        #expect(PanelController.digit(forKeyCode: UInt16(kVK_ANSI_1)) == 1)
        #expect(PanelController.digit(forKeyCode: UInt16(kVK_ANSI_9)) == 9)
        #expect(PanelController.digit(forKeyCode: UInt16(kVK_ANSI_Keypad4)) == 4)
        #expect(PanelController.digit(forKeyCode: UInt16(kVK_ANSI_0)) == nil)
        #expect(PanelController.digit(forKeyCode: UInt16(kVK_ANSI_A)) == nil)
    }

    @Test func keysToggleCloseOrPass() {
        func action(_ code: Int, _ modifiers: NSEvent.ModifierFlags = [], isRepeat: Bool = false) -> PanelController.KeyAction {
            PanelController.keyAction(keyCode: UInt16(code), modifiers: modifiers, isRepeat: isRepeat, typeCount: 3)
        }
        #expect(action(kVK_ANSI_2) == .toggle(index: 1, exclusive: false))
        #expect(action(kVK_ANSI_Keypad3, .option) == .toggle(index: 2, exclusive: true))
        #expect(action(kVK_ANSI_4) == .pass)
        #expect(action(kVK_ANSI_1, .command) == .pass)
        #expect(action(kVK_ANSI_A) == .pass)
        #expect(action(kVK_Escape) == .close)
    }

    @Test func aHeldKeyActsOnce() {
        func action(_ code: Int, _ modifiers: NSEvent.ModifierFlags = []) -> PanelController.KeyAction {
            PanelController.keyAction(keyCode: UInt16(code), modifiers: modifiers, isRepeat: true, typeCount: 3)
        }
        #expect(action(kVK_ANSI_1) == .ignore)
        #expect(action(kVK_ANSI_1, .option) == .ignore)
        #expect(action(kVK_Escape) == .ignore)
        // Keys the panel does not handle still go on as before.
        #expect(action(kVK_ANSI_9) == .pass)
        #expect(action(kVK_ANSI_W, .command) == .pass)
    }
}

@Suite struct AppEnvironmentTests {
    @Test func profileNamesKeepOnlySafeCharacters() {
        #expect(AppEnvironment.profileName(from: "dev") == "dev")
        #expect(AppEnvironment.profileName(from: "ui-test_2") == "ui-test_2")
        #expect(AppEnvironment.profileName(from: "../../etc pass") == "etcpass")
        #expect(AppEnvironment.profileName(from: "") == nil)
        #expect(AppEnvironment.profileName(from: "///") == nil)
        #expect(AppEnvironment.profileName(from: nil) == nil)
    }

    @Test func databaseAndBackupsLiveInTheDataDirectory() {
        let directory = URL(fileURLWithPath: "/tmp/MyTime-example", isDirectory: true)
        let environment = AppEnvironment(profile: "example", dataDirectory: directory, defaults: .standard)
        #expect(environment.databaseURL.path == "/tmp/MyTime-example/mytime.sqlite")
        #expect(environment.backupsDirectory.path == "/tmp/MyTime-example/Backups")
    }
}

@MainActor
@Suite struct AppSettingsTests {
    /// A private preferences domain that is emptied again when the test ends.
    private final class Scratch {
        let name = "MyTimeTests-\(UUID().uuidString)"
        let defaults: UserDefaults
        init() { defaults = UserDefaults(suiteName: name)! }
        deinit { defaults.removePersistentDomain(forName: name) }
    }

    @Test func defaultsForAFreshInstall() {
        let scratch = Scratch()
        let settings = AppSettings(defaults: scratch.defaults)
        #expect(settings.menuBarDisplay == .nameAndTime)
        #expect(settings.menuBarShowsSeconds == false)
        #expect(settings.panelHotKey == .defaultPanel)
        #expect(settings.stopAllHotKey == nil)
        #expect(settings.autoExportEnabled == false)
        #expect(settings.backupKeepCount == 14)
    }

    @Test func changesSurviveARelaunch() {
        let scratch = Scratch()
        let settings = AppSettings(defaults: scratch.defaults)
        let stop = HotKey(keyCode: UInt32(kVK_ANSI_S), carbonModifiers: UInt32(controlKey | cmdKey), keyLabel: "S")
        settings.menuBarDisplay = .timeOnly
        settings.menuBarShowsSeconds = true
        settings.stopAllHotKey = stop
        settings.backupKeepCount = 90
        settings.autoExportEnabled = true
        settings.autoExportFolderPath = "/Users/example/Documents"

        let relaunched = AppSettings(defaults: scratch.defaults)
        #expect(relaunched.menuBarDisplay == .timeOnly)
        #expect(relaunched.menuBarShowsSeconds)
        #expect(relaunched.stopAllHotKey == stop)
        #expect(relaunched.backupKeepCount == 90)
        #expect(relaunched.autoExportEnabled)
        #expect(relaunched.autoExportFolderPath == "/Users/example/Documents")
    }

    @Test func aClearedShortcutStaysClearedRatherThanReturningToTheDefault() {
        let scratch = Scratch()
        AppSettings(defaults: scratch.defaults).panelHotKey = nil
        #expect(AppSettings(defaults: scratch.defaults).panelHotKey == nil)
    }

    @Test func anUnknownKeepCountFallsBackToFourteen() {
        let scratch = Scratch()
        scratch.defaults.set(5, forKey: "backupKeepCount")
        #expect(AppSettings(defaults: scratch.defaults).backupKeepCount == 14)
    }

    @Test func shortcutSymbolsComeInTheStandardOrder() {
        #expect(HotKey.defaultPanel.displayParts == ["⌃", "⌥", "Space"])
        let all = HotKey(keyCode: 0, carbonModifiers: UInt32(cmdKey | shiftKey | optionKey | controlKey), keyLabel: "A")
        #expect(all.displayParts == ["⌃", "⌥", "⇧", "⌘", "A"])
        #expect(HotKey.carbonModifiers(from: [.control, .option]) == UInt32(controlKey | optionKey))
        #expect(HotKey.carbonModifiers(from: [.command, .shift, .capsLock]) == UInt32(cmdKey | shiftKey))
    }
}
