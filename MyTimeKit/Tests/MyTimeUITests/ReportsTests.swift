import AppKit
import Foundation
import MyTimeCore
import SwiftUI
import Testing
@testable import MyTimeUI

/// Monday-first weeks, as the mockups draw them, in a zone with daylight saving.
private let calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "America/New_York")!
    calendar.locale = Locale(identifier: "en_US")
    calendar.firstWeekday = 2
    return calendar
}()

private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
    calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
}

/// Sunday 6 December 2026, 3:14:40 PM, as in the sample data.
private let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 6, hour: 15, minute: 14, second: 40))!

@Suite struct ReportPeriodTests {
    @Test func weekFollowsTheCalendarsFirstWeekday() {
        let interval = ReportPeriod(range: .week, anchor: now).interval(calendar: calendar, now: now, earliest: nil)
        #expect(interval.start == date(2026, 11, 30))
        #expect(interval.end == date(2026, 12, 7))
    }

    @Test func dayMonthAndYearCoverTheirCalendarUnit() {
        #expect(ReportPeriod(range: .day, anchor: now).interval(calendar: calendar, now: now, earliest: nil)
            == DateInterval(start: date(2026, 12, 6), end: date(2026, 12, 7)))
        #expect(ReportPeriod(range: .month, anchor: now).interval(calendar: calendar, now: now, earliest: nil)
            == DateInterval(start: date(2026, 12, 1), end: date(2027, 1, 1)))
        #expect(ReportPeriod(range: .year, anchor: now).interval(calendar: calendar, now: now, earliest: nil)
            == DateInterval(start: date(2026, 1, 1), end: date(2027, 1, 1)))
    }

    @Test func allTimeRunsFromTheFirstEntrysDayToTheEndOfToday() {
        let period = ReportPeriod(range: .all, anchor: now)
        #expect(period.interval(calendar: calendar, now: now, earliest: date(2024, 11, 13, 9))
            == DateInterval(start: date(2024, 11, 13), end: date(2026, 12, 7)))
        // No entries: just today.
        #expect(period.interval(calendar: calendar, now: now, earliest: nil)
            == DateInterval(start: date(2026, 12, 6), end: date(2026, 12, 7)))
    }

    @Test func movingStepsWholePeriods() {
        let month = ReportPeriod(range: .month, anchor: date(2026, 3, 31, 12))
        let previous = month.moved(by: -1, calendar: calendar)
        #expect(previous.interval(calendar: calendar, now: now, earliest: nil).start == date(2026, 2, 1))
        let week = ReportPeriod(range: .week, anchor: now).moved(by: -1, calendar: calendar)
        #expect(week.interval(calendar: calendar, now: now, earliest: nil).start == date(2026, 11, 23))
        let day = ReportPeriod(range: .day, anchor: date(2026, 3, 8, 12)).moved(by: 1, calendar: calendar)
        // Across the spring-forward night the next day still starts at midnight.
        #expect(day.interval(calendar: calendar, now: now, earliest: nil).start == date(2026, 3, 9))
        let all = ReportPeriod(range: .all, anchor: now)
        #expect(all.moved(by: -1, calendar: calendar) == all)
    }

    @Test func cannotMovePastToday() {
        #expect(!ReportPeriod(range: .week, anchor: now).canMoveForward(calendar: calendar, now: now))
        #expect(ReportPeriod(range: .week, anchor: date(2026, 11, 29)).canMoveForward(calendar: calendar, now: now))
        #expect(!ReportPeriod(range: .all, anchor: now).canMoveForward(calendar: calendar, now: now))
        #expect(!ReportPeriod(range: .all, anchor: now).canMove)
    }
}

@Suite struct ReportFormatTests {
    @Test func periodTitles() {
        func title(_ range: ReportRange, _ start: Date, _ end: Date) -> String {
            ReportFormat.periodTitle(range, interval: DateInterval(start: start, end: end), calendar: calendar)
        }
        #expect(title(.day, date(2026, 12, 6), date(2026, 12, 7)) == "Sunday, Dec 6, 2026")
        #expect(title(.week, date(2026, 11, 30), date(2026, 12, 7)) == "Nov 30 to Dec 6, 2026")
        #expect(title(.week, date(2026, 12, 28), date(2027, 1, 4)) == "Dec 28, 2026 to Jan 3, 2027")
        #expect(title(.month, date(2026, 12, 1), date(2027, 1, 1)) == "December 2026")
        #expect(title(.year, date(2026, 1, 1), date(2027, 1, 1)) == "2026")
        #expect(title(.all, date(2024, 11, 13), date(2026, 12, 7)) == "Nov 13, 2024 to Dec 6, 2026")
        #expect(title(.all, date(2026, 12, 6), date(2026, 12, 7)) == "Dec 6, 2026")
    }

    @Test func trackedDays() {
        #expect(ReportFormat.trackedDays(0) == "No days with tracked time")
        #expect(ReportFormat.trackedDays(1) == "1 day with tracked time")
        #expect(ReportFormat.trackedDays(6) == "6 days with tracked time")
    }

    @Test func percent() {
        #expect(ReportFormat.percent(25 * 3600 + 18 * 60, of: 44 * 3600 + 42 * 60) == "57%")
        #expect(ReportFormat.percent(10, of: 10) == "100%")
        #expect(ReportFormat.percent(1, of: 100_000) == "<1%")
        #expect(ReportFormat.percent(0, of: 100) == "0%")
        #expect(ReportFormat.percent(5, of: 0) == "")
        #expect(ReportFormat.percent(996, of: 1000) == ">99%")
    }

    @Test func longestDayNamesTheDayAsPreciselyAsTheRangeNeeds() {
        let wednesday = date(2026, 12, 2)
        let seconds = 8 * 3600 + 24 * 60
        #expect(ReportFormat.longestDay(wednesday, seconds: seconds, range: .week, calendar: calendar) == "longest: Wed, 8h 24m")
        #expect(ReportFormat.longestDay(wednesday, seconds: seconds, range: .month, calendar: calendar) == "longest: Dec 2, 8h 24m")
        #expect(ReportFormat.longestDay(wednesday, seconds: seconds, range: .all, calendar: calendar) == "longest: Dec 2, 2026, 8h 24m")
    }

    @Test func bucketLabelsAndTotals() {
        #expect(ReportFormat.bucketLabel(date(2026, 11, 30), range: .week, calendar: calendar) == "Mon")
        #expect(ReportFormat.bucketLabel(date(2026, 12, 14), range: .month, calendar: calendar) == "14")
        #expect(ReportFormat.bucketLabel(date(2026, 3, 1), range: .year, calendar: calendar) == "Mar")
        #expect(ReportFormat.bucketLabel(date(2025, 3, 1), range: .all, calendar: calendar) == "Mar 2025")
        #expect(ReportFormat.bucketTotal(8 * 3600 + 6 * 60, range: .week) == "8h 06m")
        #expect(ReportFormat.bucketTotal(8 * 3600 + 6 * 60, range: .month) == "8:06")
        #expect(ReportFormat.bucketTotal(0, range: .month) == "—")
        #expect(ReportFormat.bucketTotal(0, range: .week) == "—")
    }

    @Test func shareTileDropsTheParentSuffixFromTheChildsName() {
        #expect(ReportFormat.shareTitle(child: "Coding @ Work", parent: "Work") == "Coding share of Work")
        #expect(ReportFormat.shareTitle(child: "Coding @ work", parent: "Work") == "Coding share of Work")
        #expect(ReportFormat.shareTitle(child: "Meetings", parent: "Work") == "Meetings share of Work")
        #expect(ReportFormat.shortChildName(" @ Work", parent: "Work") == " @ Work")
        #expect(ReportFormat.shareDetail(child: 25 * 3600 + 18 * 60, parent: 44 * 3600 + 42 * 60) == "25h 18m of 44h 42m")
    }

    @Test func exportFileName() {
        #expect(ReportFormat.exportFileName(DateInterval(start: date(2026, 11, 30), end: date(2026, 12, 7)), calendar: calendar)
            == "MyTime 2026-11-30 to 2026-12-06.csv")
        #expect(ReportFormat.exportFileName(DateInterval(start: date(2026, 12, 6), end: date(2026, 12, 7)), calendar: calendar)
            == "MyTime 2026-12-06.csv")
        var buddhist = Calendar(identifier: .buddhist)
        buddhist.timeZone = calendar.timeZone
        #expect(ReportFormat.exportFileName(DateInterval(start: date(2026, 12, 6), end: date(2026, 12, 7)), calendar: buddhist)
            == "MyTime 2026-12-06.csv")
    }

    @Test func axisHours() {
        #expect(ReportFormat.axisHours(0) == "0")
        #expect(ReportFormat.axisHours(0.5) == "30m")
        #expect(ReportFormat.axisHours(6) == "6h")
        #expect(ReportFormat.axisHours(7.5) == "7.5h")
    }

    @Test func chartLabelsThinOutWhenCrowded() {
        #expect(ReportChart.labelStride(count: 7, width: 900, labelWidth: 64) == 1)
        #expect(ReportChart.labelStride(count: 31, width: 500, labelWidth: 48) == 4)
        #expect(ReportChart.labelStride(count: 0, width: 500, labelWidth: 48) == 1)
    }
}

@Suite struct ReportBuilderTests {
    let work = ActivityType(name: "Work", colorHex: "#2456C2", sortOrder: 0)
    let inHouse = ActivityType(name: "In House", colorHex: "#0F8F84", sortOrder: 1)
    let idle = ActivityType(name: "Idle", colorHex: "#4A5568", sortOrder: 2)
    var coding: ActivityType { ActivityType(id: codingID, name: "Coding @ Work", parentID: work.id, colorHex: "#E8892A", sortOrder: 0) }
    var meetings: ActivityType { ActivityType(id: meetingsID, name: "Meetings", parentID: work.id, colorHex: "#7A4FC4", sortOrder: 1) }
    let codingID = UUID()
    let meetingsID = UUID()

    var types: [ActivityType] { [work, coding, meetings, inHouse, idle] }

    func entry(_ type: ActivityType, _ day: Int, _ from: (Int, Int), _ to: (Int, Int)?) -> Entry {
        Entry(typeID: type.id, start: date(2026, 12, day, from.0, from.1),
              end: to.map { date(2026, 12, day, $0.0, $0.1) })
    }

    /// Mon 30 Nov to Sun 6 Dec. Work 9–17 Tuesday with Coding 10–12 inside it; In House 18–19 Tuesday;
    /// Wednesday Work 9–12 with Coding 9–11 and Meetings 10–12, overlapping each other.
    var entries: [Entry] {
        [
            entry(work, 1, (9, 0), (17, 0)),
            entry(coding, 1, (10, 0), (12, 0)),
            entry(inHouse, 1, (18, 0), (19, 0)),
            entry(work, 2, (9, 0), (12, 0)),
            entry(coding, 2, (9, 0), (11, 0)),
            entry(meetings, 2, (10, 0), (12, 0)),
        ]
    }

    var week: DateInterval { DateInterval(start: date(2026, 11, 30), end: date(2026, 12, 7)) }

    func make(_ entries: [Entry], range: ReportRange = .week, interval: DateInterval? = nil) -> Report {
        Report.make(entries: entries, types: types, range: range, interval: interval ?? week, calendar: calendar, now: now)
    }

    @Test func figuresComeFromTotals() {
        let report = make(entries)
        let summary = Totals.summary(entries: entries, types: types, in: week, now: now)
        #expect(report.trackedSeconds == summary.trackedSeconds)
        #expect(report.trackedSeconds == 12 * 3600)
        #expect(report.trackedDays == 2)
        #expect(report.averagePerTrackedDay == 6 * 3600)
        #expect(report.longestDay?.day == date(2026, 12, 1))
        #expect(report.longestDay?.summary.trackedSeconds == 9 * 3600)
    }

    @Test func rowsListParentsWithChildrenAndNothingElseThenTheTotal() {
        let rows = make(entries).rows
        #expect(rows.map(\.name) == ["Work", "Coding @ Work", "Meetings", "Work, nothing else", "In House", "Total tracked"])
        #expect(rows.map(\.kind) == [.type, .child, .child, .nothingElse, .type, .total])
        // Work's rollup is 11h, counted once though children overlap it and each other.
        #expect(rows.map(\.seconds) == [11 * 3600, 4 * 3600, 2 * 3600, 6 * 3600, 3600, 12 * 3600])
        #expect(rows[0].share == "92%")
        #expect(rows.last?.share == "")
        #expect(rows.last?.fraction == 1)
        // Idle had no time, so it is left out.
        #expect(!rows.contains { $0.name == "Idle" })
    }

    @Test func aParentWhoseChildrenHadNoTimeHasNoNothingElseRow() {
        let rows = make([entry(work, 1, (9, 0), (10, 0))]).rows
        #expect(rows.map(\.name) == ["Work", "Total tracked"])
    }

    @Test func shareIsTheLargestChildAgainstItsParent() throws {
        let share = try #require(make(entries).share)
        #expect(share.childName == "Coding @ Work")
        #expect(share.parentName == "Work")
        #expect(share.childSeconds == 4 * 3600)
        #expect(share.parentSeconds == 11 * 3600)
        #expect(make([entry(inHouse, 1, (9, 0), (10, 0))]).share == nil)
    }

    @Test func seriesAreChildrenThenNothingElseThenOtherTypes() {
        let series = make(entries).series
        #expect(series.map(\.name) == ["Coding @ Work", "Meetings", "Work, nothing else", "In House"])
        #expect(series.map(\.group) == [work.id, work.id, work.id, inHouse.id])
    }

    @Test func eachBarStacksToItsParentsRollup() {
        let report = make(entries)
        #expect(report.buckets.count == 7)
        #expect(report.buckets.map(\.label) == ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"])
        #expect(report.buckets.map(\.trackedSeconds) == [0, 9 * 3600, 3 * 3600, 0, 0, 0, 0])
        let days = Totals.byDay(entries: entries, types: types, in: week, calendar: calendar, now: now)
        for (bucket, day) in zip(report.buckets, days) {
            let workPieces = report.segments.filter { $0.bucketKey == bucket.key && $0.group == work.id.uuidString }
            #expect(workPieces.map(\.seconds).reduce(0, +) == day.summary.rollupSeconds[work.id] ?? 0)
        }
        // Wednesday: Coding 9–11 first, then only the hour of Meetings it does not already cover.
        let wednesday = report.segments.filter { $0.bucketKey == report.buckets[2].key }
        #expect(wednesday.map(\.name) == ["Coding @ Work", "Meetings"])
        #expect(wednesday.map(\.seconds) == [2 * 3600, 3600])
        // Tuesday: Coding, Work alone, and In House beside them.
        let tuesday = report.segments.filter { $0.bucketKey == report.buckets[1].key }
        #expect(tuesday.map(\.name) == ["Coding @ Work", "Work, nothing else", "In House"])
        #expect(tuesday.map(\.seconds) == [2 * 3600, 6 * 3600, 3600])
    }

    @Test func runningEntriesCountUpToNow() {
        let running = entry(work, 6, (15, 0), nil)
        let report = make([running])
        #expect(report.trackedSeconds == 14 * 60 + 40)
    }

    @Test func longRangesGoByMonth() {
        let year = DateInterval(start: date(2026, 1, 1), end: date(2027, 1, 1))
        let report = make(entries, range: .year, interval: year)
        #expect(report.buckets.count == 12)
        #expect(report.buckets.last?.trackedSeconds == 12 * 3600)
        #expect(report.buckets.first?.label == "Jan")
    }

    @Test func anEmptyRangeHasOnlyTheTotalRow() {
        let report = make([])
        #expect(report.isEmpty)
        #expect(report.trackedDays == 0)
        #expect(report.averagePerTrackedDay == nil)
        #expect(report.longestDay == nil)
        #expect(report.rows.map(\.kind) == [.total])
        #expect(report.series.isEmpty)
        #expect(report.segments.isEmpty)
        #expect(report.buckets.count == 7)
    }

    @Test func archivedTypesWithTimeStillAppear() {
        var archived = inHouse
        archived.archivedAt = date(2026, 12, 5)
        let report = Report.make(entries: entries, types: [work, coding, meetings, archived], range: .week,
                                 interval: week, calendar: calendar, now: now)
        #expect(report.rows.contains { $0.name == "In House" })
    }

    @Test func bucketSpansAreCutToTheRange() {
        let range = DateInterval(start: date(2026, 11, 15), end: date(2027, 2, 10))
        let spans = Report.bucketSpans(range, unit: .month, calendar: calendar)
        #expect(spans.count == 4)
        #expect(spans.first?.start == date(2026, 11, 15))
        #expect(spans.last?.end == date(2027, 2, 10))
    }

    /// Ten thousand entries over five years, the size the brief asks about. It runs off the main
    /// actor either way; this keeps an eye on it staying well under a second.
    @Test func tenThousandEntriesBuildQuickly() {
        var many: [Entry] = []
        let start = date(2021, 12, 6, 9)
        for index in 0..<10_000 {
            let begin = start.addingTimeInterval(Double(index) * 4.4 * 3600)
            many.append(Entry(typeID: [work.id, codingID, inHouse.id][index % 3], start: begin,
                              end: begin.addingTimeInterval(Double(30 + index % 120) * 60)))
        }
        let interval = ReportPeriod(range: .all, anchor: now).interval(calendar: calendar, now: now, earliest: many.first?.start)
        let clock = ContinuousClock()
        var report = Report()
        let elapsed = clock.measure {
            report = Report.make(entries: many, types: types, range: .all, interval: interval, calendar: calendar, now: now)
        }
        #expect(report.buckets.count == 61)
        #expect(elapsed < .seconds(2))
        print("Report.make with 10,000 entries, all time:", elapsed)
    }
}

/// With a live clock the default period must stay put between redraws; an anchor taken from
/// `now()` on every redraw once made the load task restart forever.
@MainActor
@Suite struct ReportsViewLoadTests {
    final class Counter { var calls = 0 }

    @Test func theDefaultPeriodLoadsOnceAndSettles() async throws {
        let store = try Store(location: .inMemory)
        let counter = Counter()
        let model = AppModel(store: store, calendar: calendar, clock: {
            counter.calls += 1
            return Date()
        })
        await model.reload()
        let suite = "ReportsViewLoadTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let view = ReportsView().appEnvironment(model: model, settings: AppSettings(defaults: defaults),
                                                navigation: Navigation(), actions: AppActions())
        let window = NSWindow(contentRect: NSRect(x: -30_000, y: -30_000, width: 1000, height: 800),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view)
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        try await Task.sleep(for: .milliseconds(400))
        let settled = counter.calls
        try await Task.sleep(for: .seconds(1))
        #expect(counter.calls - settled < 20)
    }
}
