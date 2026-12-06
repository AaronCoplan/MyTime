import Foundation
import MyTimeCore
import Testing
@testable import MyTimeUI

@Suite struct PanelContentTests {
    let locale = Locale(identifier: "en_US")
    let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar
    }()

    func at(_ hour: Int, _ minute: Int, _ second: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: 6, hour: hour, minute: minute, second: second))!
    }

    /// The system puts a narrow no-break space before AM/PM; compare with a plain one.
    func plain(_ text: String) -> String { text.replacingOccurrences(of: "\u{202F}", with: " ") }

    let work: ActivityType
    let coding: ActivityType
    let inHouse = ActivityType(name: "In House", colorHex: "#0F8F84")

    init() {
        work = ActivityType(name: "Work", colorHex: "#2456C2")
        coding = ActivityType(name: "Coding @ Work", parentID: work.id, colorHex: "#E8892A")
    }

    func content(_ types: [ActivityType], running: [Entry]) -> PanelContent {
        PanelContent.make(types: types, running: running, locale: locale, calendar: calendar)
    }

    @Test func runningAndStoppedRows() {
        let panel = content([work, coding, inHouse], running: [
            Entry(typeID: work.id, start: at(9, 2)),
            Entry(typeID: coding.id, start: at(14, 32, 30)),
        ])
        #expect(panel.rows.map(\.name) == ["Work", "Coding @ Work", "In House"])
        #expect(panel.rows.map(\.isRunning) == [true, true, false])
        #expect(plain(panel.rows[0].subtitle) == "since 9:02 AM")
        #expect(plain(panel.rows[1].subtitle) == "since 2:32 PM")
        #expect(panel.rows[2].subtitle == "click to start")
        #expect(panel.runningCount == 2)
        #expect(panel.runningLabel == "2 running")
        #expect(!panel.isEmpty)
    }

    @Test func childRowsAreIndented() {
        let panel = content([work, coding, inHouse], running: [])
        #expect(panel.rows.map(\.leadingInset) == [14, 36, 14])
        #expect(panel.rows.map(\.isChild) == [false, true, false])
    }

    @Test func sessionClockCountsWholeSeconds() {
        let panel = content([work, inHouse], running: [Entry(typeID: work.id, start: at(9, 2))])
        let now = at(15, 14, 40).addingTimeInterval(0.9)
        #expect(panel.rows[0].sessionSeconds(now: now) == 6 * 3600 + 12 * 60 + 40)
        #expect(panel.rows[0].sessionText(now: now) == "6:12:40")
        #expect(panel.rows[1].sessionSeconds(now: now) == 0)
        #expect(panel.rows[1].sessionText(now: now) == nil)
        // A clock that is behind the start (a changed system clock) shows zero, not a negative time.
        #expect(panel.rows[0].sessionText(now: at(9, 0)) == "0:00:00")
    }

    @Test func nothingRunningHasNoHeader() {
        let panel = content([work, inHouse], running: [])
        #expect(panel.runningCount == 0)
        #expect(panel.runningLabel == nil)
    }

    @Test func emptyStateHasNoRowsAndNoHint() {
        let panel = content([], running: [])
        #expect(panel.isEmpty)
        #expect(panel.keyHint == nil)
        #expect(panel.runningLabel == nil)
    }

    @Test func keyHintCountsTypesUpToNine() {
        func hint(_ count: Int) -> String? {
            content((0..<count).map { ActivityType(name: "T\($0)", colorHex: "#2456C2") }, running: []).keyHint
        }
        #expect(hint(1) == "key 1 toggles a type")
        #expect(hint(3) == "keys 1–3 toggle a type")
        #expect(hint(9) == "keys 1–9 toggle a type")
        #expect(hint(14) == "keys 1–9 toggle a type")
    }

    @Test func accessibilityLabels() {
        let panel = content([work, inHouse], running: [Entry(typeID: work.id, start: at(9, 2))])
        let now = at(15, 14, 40)
        #expect(plain(panel.rows[0].accessibilityLabel(now: now, locale: locale))
                == "Work, running since 9:02 AM, 6 hours, 12 minutes")
        #expect(panel.rows[1].accessibilityLabel(now: now, locale: locale) == "In House, not running")
    }

    @Test func spokenDurations() {
        #expect(PanelContent.spokenDuration(40, locale: locale) == "40 seconds")
        #expect(PanelContent.spokenDuration(12 * 60 + 59, locale: locale) == "12 minutes")
        #expect(PanelContent.spokenDuration(3600 + 30, locale: locale) == "1 hour")
        #expect(PanelContent.spokenDuration(-5, locale: locale) == "0 seconds")
    }

    @Test func trackedTextShowsZeroInsteadOfDash() {
        #expect(PanelContent.trackedText(0) == "0m")
        #expect(PanelContent.trackedText(59) == "0m")
        #expect(PanelContent.trackedText(47 * 60) == "47m")
        #expect(PanelContent.trackedText(6 * 3600 + 12 * 60 + 40) == "6h 12m")
    }

    @Test func listScrollsOnlyPastEightRows() {
        #expect(PanelContent.listHeight(rowCount: 3) == nil)
        #expect(PanelContent.listHeight(rowCount: 8) == nil)
        #expect(PanelContent.listHeight(rowCount: 9) == 8.5 * 54)
        #expect(PanelContent.listHeight(rowCount: 40) == 8.5 * 54)
    }

    @Test func timelineKeepsEveryTypeWhenTheListIsShort() {
        let types = [work, coding, inHouse]
        let summary = TimeSummary(trackedSeconds: 60, rollupSeconds: [work.id: 60])
        #expect(PanelContent.timelineTypes(types, summary: summary, running: []) == types)
    }

    @Test func timelineDropsIdleTypesWhenTheListIsLong() {
        let types = (0..<12).map { ActivityType(name: "T\($0)", colorHex: "#2456C2", sortOrder: $0) }
        let summary = TimeSummary(trackedSeconds: 600, rollupSeconds: [types[2].id: 600, types[7].id: 30])
        // Started this very second: no time yet, but it is running, so it keeps its lane.
        let running = [Entry(typeID: types[10].id, start: at(15, 14, 40))]
        let kept = PanelContent.timelineTypes(types, summary: summary, running: running)
        #expect(kept.map(\.name) == ["T2", "T7", "T10"])
    }

    @Test func timelineKeepsTheBusiestEightOnABusyDay() {
        let types = (0..<12).map { ActivityType(name: "T\($0)", colorHex: "#2456C2", sortOrder: $0) }
        // Time grows down the list, except T3 which has as little as T0. Lanes keep display order.
        var seconds = Dictionary(uniqueKeysWithValues: types.enumerated().map { ($1.id, 60 * ($0 + 1)) })
        seconds[types[3].id] = 60
        let kept = PanelContent.timelineTypes(types, summary: TimeSummary(rollupSeconds: seconds), running: [])
        #expect(kept.map(\.name) == ["T4", "T5", "T6", "T7", "T8", "T9", "T10", "T11"])
        seconds[types[0].id] = 99_999
        let withFirst = PanelContent.timelineTypes(types, summary: TimeSummary(rollupSeconds: seconds), running: [])
        #expect(withFirst.map(\.name) == ["T0", "T5", "T6", "T7", "T8", "T9", "T10", "T11"])
    }
}
