import Foundation
import MyTimeCore
import Testing
@testable import MyTimeUI

@Suite struct DayTimelineTests {
    private static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Chicago")!
        return calendar
    }

    private static let day = calendar.dateInterval(
        of: .day, for: calendar.date(from: DateComponents(year: 2026, month: 3, day: 10, hour: 12))!)!

    private static func at(_ hour: Int, _ minute: Int = 0) -> Date {
        day.start.addingTimeInterval(TimeInterval(hour * 3600 + minute * 60))
    }

    private static func span(_ fromHour: Int, _ fromMinute: Int, _ toHour: Int, _ toMinute: Int) -> DateInterval {
        DateInterval(start: at(fromHour, fromMinute), end: at(toHour, toMinute))
    }

    private func window(_ spans: [DateInterval]) -> DateInterval {
        DayTimeline.window(for: Self.day, covering: spans, calendar: Self.calendar)
    }

    @Test func anEmptyDayShowsWorkingHours() {
        #expect(window([]) == Self.span(8, 0, 18, 0))
    }

    @Test func timeInsideWorkingHoursLeavesTheWindowAlone() {
        #expect(window([Self.span(9, 2, 15, 14)]) == Self.span(8, 0, 18, 0))
    }

    @Test func earlyAndLateTimeWidensToWholeHours() {
        #expect(window([Self.span(6, 40, 7, 10), Self.span(19, 0, 20, 20)]) == Self.span(6, 0, 21, 0))
    }

    @Test func anEndExactlyOnTheHourDoesNotAddAnother() {
        #expect(window([Self.span(17, 0, 20, 0)]) == Self.span(8, 0, 20, 0))
    }

    @Test func timeFromOtherDaysIsClippedToThisOne() {
        let overnight = DateInterval(start: Self.at(-3), end: Self.at(1, 30))
        #expect(window([overnight]) == Self.span(0, 0, 18, 0))
        let yesterday = DateInterval(start: Self.at(-5), end: Self.at(-2))
        #expect(window([yesterday]) == Self.span(8, 0, 18, 0))
    }

    @Test func axisLabelsNameTheEndsAndNoon() {
        let marks = DayTimeline.axisMarks(for: Self.span(8, 0, 18, 0), calendar: Self.calendar)
        #expect(marks.map(\.label) == ["8 AM", "10", "12 PM", "2", "4", "6 PM"])
        #expect(marks.first?.date == Self.at(8))
        #expect(marks.last?.date == Self.at(18))
    }

    @Test func aWholeDayUsesWiderSteps() {
        let marks = DayTimeline.axisMarks(for: Self.day, calendar: Self.calendar)
        #expect(marks.map(\.label) == ["12 AM", "4", "8", "12 PM", "4", "8", "12 AM"])
    }

    @Test func positionsRunFromZeroToOneAndClamp() {
        let window = Self.span(8, 0, 18, 0)
        #expect(DayTimeline.position(of: Self.at(8), in: window) == 0)
        #expect(DayTimeline.position(of: Self.at(13), in: window) == 0.5)
        #expect(DayTimeline.position(of: Self.at(18), in: window) == 1)
        #expect(DayTimeline.position(of: Self.at(3), in: window) == 0)
        #expect(DayTimeline.position(of: Self.at(22), in: window) == 1)
    }

    @Test func shortStretchesStayVisible() {
        let window = Self.span(8, 0, 18, 0)
        let normal = DayTimeline.frame(of: Self.span(13, 0, 15, 30), in: window, width: 200)
        #expect(normal.minX == 100)
        #expect(normal.width == 50)
        let blip = DayTimeline.frame(of: Self.span(13, 0, 13, 1), in: window, width: 200)
        #expect(blip.width == 2)
        // At the very end the minimum width must not push the mark past the bar.
        let last = DayTimeline.frame(of: Self.span(17, 59, 18, 0), in: window, width: 200)
        #expect(last.minX + last.width <= 200)
    }

    @Test func contentRollsChildrenIntoTheirParent() {
        let work = ActivityType(name: "Work", colorHex: "#2456C2", sortOrder: 0)
        let coding = ActivityType(name: "Coding @ Work", parentID: work.id, colorHex: "#E8892A", sortOrder: 0)
        let house = ActivityType(name: "In House", colorHex: "#0F8F84", sortOrder: 1)
        let entries = [
            Entry(typeID: work.id, start: Self.at(9), end: Self.at(12)),
            // Half inside Work, half after it: the parent's total is the union, not the sum.
            Entry(typeID: coding.id, start: Self.at(11), end: Self.at(13)),
            Entry(typeID: house.id, start: Self.at(19), end: nil),
        ]
        let types = [work, coding, house]
        let content = DayTimeline.Content.make(day: Self.day, entries: entries, types: types, allTypes: types,
                                               calendar: Self.calendar, now: Self.at(19, 30))
        #expect(content.lanes.map(\.name) == ["Work", "Coding @ Work", "In House"])
        #expect(content.lanes.map(\.totalSeconds) == [4 * 3600, 2 * 3600, 1800])
        #expect(content.lanes.map(\.isChild) == [false, true, false])
        #expect(content.trackedSeconds == 4 * 3600 + 1800)
        #expect(content.window == Self.span(8, 0, 20, 0))
        #expect(content.lanes[2].segments == [Self.span(19, 0, 19, 30)])
    }
}
