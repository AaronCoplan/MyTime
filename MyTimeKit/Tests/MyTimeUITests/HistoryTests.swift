import AppKit
import Foundation
import MyTimeCore
import SwiftUI
import Testing
@testable import MyTimeUI

private func calendar(firstWeekday: Int = 1) -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "America/New_York")!
    calendar.locale = Locale(identifier: "en_US")
    calendar.firstWeekday = firstWeekday
    return calendar
}

private func date(_ cal: Calendar, _ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0, _ s: Int = 0) -> Date {
    cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min, second: s))!
}

/// Formatters put a narrow no-break space before AM/PM; tests compare with a plain one.
private func plain(_ text: String) -> String {
    text.replacingOccurrences(of: "\u{202F}", with: " ").replacingOccurrences(of: "\u{2009}", with: " ")
}

@Suite struct HistoryWeekTests {
    let cal = calendar()
    var weeks: HistoryWeek { HistoryWeek(calendar: cal) }
    var now: Date { date(cal, 2026, 12, 6, 15, 14, 40) }

    @Test func weekFollowsTheCalendarsFirstWeekday() {
        let sundayFirst = weeks.week(containing: now)
        #expect(sundayFirst.start == date(cal, 2026, 12, 6))
        #expect(sundayFirst.end == date(cal, 2026, 12, 13))

        let monday = HistoryWeek(calendar: calendar(firstWeekday: 2)).week(containing: now)
        #expect(monday.start == date(cal, 2026, 11, 30))
        #expect(monday.end == date(cal, 2026, 12, 7))
    }

    @Test func movingByWeeks() {
        let current = weeks.week(containing: now)
        #expect(weeks.week(-1, from: current).start == date(cal, 2026, 11, 29))
        #expect(weeks.week(1, from: current).start == date(cal, 2026, 12, 13))
        #expect(weeks.week(-104, from: current).start == date(cal, 2024, 12, 8))
    }

    @Test func daysOfAWeekSpanningTheEndOfDaylightSaving() {
        // 1 November 2026 is the Sunday clocks go back in New York, so that day lasts 25 hours.
        let week = weeks.week(containing: date(cal, 2026, 11, 3))
        let days = weeks.days(in: week)
        #expect(days.count == 7)
        #expect(days.first?.start == date(cal, 2026, 11, 1), "\(days)")
        #expect(days.first?.duration == TimeInterval(25 * 3600))
        #expect(days.dropFirst().allSatisfy { $0.duration == TimeInterval(24 * 3600) })
        #expect(days.last?.end == week.end)
    }

    @Test func navigationDateIsNilForTheCurrentWeek() {
        #expect(weeks.navigationDate(for: date(cal, 2026, 12, 9), now: now) == nil)
        #expect(weeks.navigationDate(for: date(cal, 2024, 11, 13, 9), now: now) == date(cal, 2024, 11, 10))
    }

    @Test func weekLabels() {
        func label(_ y: Int, _ m: Int, _ d: Int) -> String {
            plain(weeks.label(for: weeks.week(containing: date(cal, y, m, d)), now: now))
        }
        #expect(label(2026, 12, 8) == "This week")
        #expect(label(2026, 12, 1) == "Last week")
        #expect(label(2026, 11, 25) == "Nov 22 – 28")
        #expect(label(2026, 9, 30) == "Sep 27 – Oct 3")
        #expect(label(2024, 11, 13) == "Nov 10 – 16, 2024")
        #expect(label(2025, 12, 30) == "Dec 28, 2025 – Jan 3, 2026")
    }

    @Test func dayHeadings() {
        #expect(weeks.heading(for: date(cal, 2026, 12, 6), now: now) == "Today, Sunday, December 6")
        #expect(weeks.heading(for: date(cal, 2026, 12, 4), now: now) == "Friday, December 4")
        #expect(weeks.heading(for: date(cal, 2024, 11, 13), now: now) == "Wednesday, November 13, 2024")
    }

    @Test func clockTimes() {
        let start = date(cal, 2024, 11, 13, 13, 16, 24)
        #expect(plain(weeks.time(start)) == "1:16 PM")
        #expect(plain(weeks.time(start, approximate: true)) == "about 1:16 PM")
        let nextDay = date(cal, 2024, 11, 14, 1, 30)
        #expect(plain(weeks.endTime(nextDay, start: start, approximate: false)) == "1:30 AM +1")
        #expect(plain(weeks.endTime(start.addingTimeInterval(60), start: start, approximate: true)) == "about 1:17 PM")
    }
}

@Suite struct HistoryGroupingTests {
    let cal = calendar()
    let work: ActivityType
    let coding: ActivityType
    let home = ActivityType(name: "In House", colorHex: "#0F8F84", sortOrder: 1)

    init() {
        work = ActivityType(name: "Work", colorHex: "#2456C2")
        coding = ActivityType(name: "Coding", parentID: work.id, colorHex: "#E8892A")
    }
    var types: [ActivityType] { [work, coding, home] }
    var now: Date { date(cal, 2026, 12, 9, 15) }  // Wednesday
    var week: DateInterval { HistoryWeek(calendar: cal).week(containing: now) }

    private func entry(_ type: ActivityType, _ start: Date, _ end: Date?, approximate: Bool = false) -> Entry {
        Entry(typeID: type.id, start: start, end: end, approximate: approximate)
    }

    @Test func daysAreNewestFirstWithRowsNewestFirstAndTodayAlwaysShown() {
        let entries = [
            entry(work, date(cal, 2026, 12, 7, 9), date(cal, 2026, 12, 7, 12)),
            entry(coding, date(cal, 2026, 12, 7, 10), date(cal, 2026, 12, 7, 11)),
            entry(home, date(cal, 2026, 12, 7, 18), date(cal, 2026, 12, 7, 19)),
        ]
        let days = HistoryGrouping.days(entries: entries, types: types, filter: HistoryFilter(), week: week,
                                        calendar: cal, now: now)
        #expect(days.map(\.interval.start) == [date(cal, 2026, 12, 9), date(cal, 2026, 12, 7)])
        #expect(days[0].isToday && days[0].rows.isEmpty)
        #expect(days[1].rows.map(\.typeID) == [home.id, coding.id, work.id])
    }

    @Test func emptyWeekHasNoSectionsEvenThoughTodayIsInIt() {
        #expect(HistoryGrouping.days(entries: [], types: types, filter: HistoryFilter(), week: week,
                                     calendar: cal, now: now).isEmpty)
    }

    @Test func entryCrossingMidnightIsListedOnTheDayItStarts() {
        let late = entry(home, date(cal, 2026, 12, 7, 23), date(cal, 2026, 12, 8, 1, 30))
        let days = HistoryGrouping.days(entries: [late], types: types, filter: HistoryFilter(), week: week,
                                        calendar: cal, now: now)
        // Today (9th), the 8th (time but no rows), the 7th (the row).
        #expect(days.map(\.interval.start) == [date(cal, 2026, 12, 9), date(cal, 2026, 12, 8), date(cal, 2026, 12, 7)])
        #expect(days[1].rows.isEmpty)
        #expect(days[2].rows == [late])

        let monday = HistoryGrouping.timeline(for: days[1].interval, entries: [late], types: types,
                                              filter: HistoryFilter(), calendar: cal, now: now)
        #expect(monday.totalSeconds == 90 * 60)
        let sunday = HistoryGrouping.timeline(for: days[2].interval, entries: [late], types: types,
                                              filter: HistoryFilter(), calendar: cal, now: now)
        #expect(sunday.totalSeconds == 60 * 60)
    }

    @Test func filterOnAParentIncludesItsChildren() {
        let entries = [
            entry(coding, date(cal, 2026, 12, 8, 10), date(cal, 2026, 12, 8, 11)),
            entry(home, date(cal, 2026, 12, 10, 18), date(cal, 2026, 12, 10, 19)),
        ]
        let byWork = HistoryGrouping.days(entries: entries, types: types, filter: HistoryFilter(typeID: work.id),
                                          week: week, calendar: cal, now: now)
        #expect(byWork.flatMap(\.rows).map(\.typeID) == [coding.id])

        let byHome = HistoryGrouping.days(entries: entries, types: types, filter: HistoryFilter(typeID: home.id),
                                          week: week, calendar: cal, now: now)
        #expect(byHome.flatMap(\.rows).map(\.typeID) == [home.id])

        let byChild = HistoryGrouping.days(entries: entries, types: types, filter: HistoryFilter(typeID: coding.id),
                                           week: week, calendar: cal, now: now)
        #expect(byChild.flatMap(\.rows).map(\.typeID) == [coding.id])
    }

    @Test func approximateEntriesMarkTheirDay() {
        let entries = [
            entry(work, date(cal, 2026, 12, 7, 9), date(cal, 2026, 12, 7, 12), approximate: true),
            entry(work, date(cal, 2026, 12, 8, 9), date(cal, 2026, 12, 8, 12)),
        ]
        let days = HistoryGrouping.days(entries: entries, types: types, filter: HistoryFilter(), week: week,
                                        calendar: cal, now: now)
        #expect(days.first { $0.interval.start == date(cal, 2026, 12, 7) }?.hasApproximate == true)
        #expect(days.first { $0.interval.start == date(cal, 2026, 12, 8) }?.hasApproximate == false)
    }

    @Test func timelineTotalsAreUnionsAndRollUpParents() {
        let day = cal.dateInterval(of: .day, for: date(cal, 2026, 12, 8))!
        let entries = [
            entry(work, date(cal, 2026, 12, 8, 9), date(cal, 2026, 12, 8, 12)),
            entry(coding, date(cal, 2026, 12, 8, 11), date(cal, 2026, 12, 8, 13)),  // one hour outside Work
            entry(home, date(cal, 2026, 12, 8, 12), date(cal, 2026, 12, 8, 14)),
        ]
        let all = HistoryGrouping.timeline(for: day, entries: entries, types: types, filter: HistoryFilter(),
                                           calendar: cal, now: now)
        #expect(all.totalSeconds == 5 * 3600)  // 9 to 14
        #expect(all.content.lanes.map(\.id) == [work.id, coding.id, home.id])
        #expect(all.content.lanes.first?.totalSeconds == 4 * 3600)

        let workOnly = HistoryGrouping.timeline(for: day, entries: entries, types: types,
                                                filter: HistoryFilter(typeID: work.id), calendar: cal, now: now)
        #expect(workOnly.totalSeconds == 4 * 3600)
        #expect(workOnly.content.lanes.map(\.id) == [work.id, coding.id])
    }

    @Test func lanesOnlyForTypesWithTimeThatDay() {
        let day = cal.dateInterval(of: .day, for: date(cal, 2026, 12, 8))!
        let entries = [entry(home, date(cal, 2026, 12, 8, 12), date(cal, 2026, 12, 8, 14))]
        let timeline = HistoryGrouping.timeline(for: day, entries: entries, types: types, filter: HistoryFilter(),
                                                calendar: cal, now: now)
        #expect(timeline.content.lanes.map(\.id) == [home.id])
    }

    @Test func runningEntryCountsUpToNow() {
        let day = cal.dateInterval(of: .day, for: now)!
        let running = entry(work, date(cal, 2026, 12, 9, 9), nil)
        let timeline = HistoryGrouping.timeline(for: day, entries: [running], types: types, filter: HistoryFilter(),
                                                calendar: cal, now: now)
        #expect(timeline.totalSeconds == 6 * 3600)
    }

    @Test func latestEntriesPrefersTheMostRecentBeforeTheWeek() {
        let before = [entry(work, date(cal, 2024, 11, 13, 9), date(cal, 2024, 11, 13, 10)),
                      entry(work, date(cal, 2025, 3, 1, 9), date(cal, 2025, 3, 1, 10))]
        let after = [entry(work, date(cal, 2027, 1, 5, 9), date(cal, 2027, 1, 5, 10)),
                     entry(work, date(cal, 2027, 2, 5, 9), date(cal, 2027, 2, 5, 10))]
        #expect(HistoryGrouping.latestEntryDate(outside: week, candidates: after + before) == date(cal, 2025, 3, 1, 9))
        #expect(HistoryGrouping.latestEntryDate(outside: week, candidates: after) == date(cal, 2027, 1, 5, 9))
        #expect(HistoryGrouping.latestEntryDate(outside: week, candidates: []) == nil)
    }
}

@Suite struct EntryDraftTests {
    let cal = calendar()
    let typeID = UUID()
    var now: Date { date(cal, 2026, 12, 6, 15, 14, 40) }

    private func finished(approximate: Bool = false) -> Entry {
        Entry(typeID: typeID, start: date(cal, 2024, 11, 13, 9, 0, 17), end: date(cal, 2024, 11, 13, 13, 16, 41),
              comment: "Notes", approximate: approximate)
    }

    @Test func untouchedEditKeepsEverythingIncludingTheApproximateMark() {
        let entry = finished(approximate: true)
        var draft = EntryDraft.editing(entry, now: now)
        draft.setStart(date(cal, 2024, 11, 13, 9, 0, 0))  // same minute: the picker echoing its value
        draft.comment = "  Changed  "
        let saved = draft.updatedEntry()
        #expect(saved?.start == entry.start)
        #expect(saved?.end == entry.end)
        #expect(saved?.approximate == true)
        #expect(saved?.comment == "Changed")
    }

    @Test func movingStartOrEndClearsApproximateAndDropsSeconds() {
        var draft = EntryDraft.editing(finished(approximate: true), now: now)
        draft.setStart(date(cal, 2024, 11, 13, 8, 45, 30))
        #expect(draft.start == date(cal, 2024, 11, 13, 8, 45))
        #expect(draft.updatedEntry()?.approximate == false)

        var endOnly = EntryDraft.editing(finished(approximate: true), now: now)
        endOnly.setEnd(date(cal, 2024, 11, 13, 14, 0))
        #expect(endOnly.updatedEntry()?.approximate == false)
        #expect(endOnly.updatedEntry()?.end == date(cal, 2024, 11, 13, 14, 0))
    }

    @Test func saveNeedsAnEndAfterTheStart() {
        var draft = EntryDraft.editing(finished(), now: now)
        #expect(draft.canSave(now: now))
        draft.setEnd(date(cal, 2024, 11, 13, 8, 0))
        #expect(draft.problem(now: now) == .endNotAfterStart)
        draft.setEnd(draft.start)
        #expect(!draft.canSave(now: now))
        // Crossing midnight is fine.
        draft.setEnd(date(cal, 2024, 11, 14, 1, 0))
        #expect(draft.canSave(now: now))
        #expect(draft.durationSeconds(now: now) == 16 * 3600 - 17)
    }

    @Test func saveRefusesAnEndThatHasNotHappenedYet() {
        // `now` is December 6, 2026, 3:14:40 PM.
        var draft = EntryDraft.editing(Entry(typeID: typeID, start: date(cal, 2026, 12, 6, 9, 0),
                                             end: date(cal, 2026, 12, 6, 10, 0)), now: now)
        #expect(draft.canSave(now: now))
        draft.setEnd(date(cal, 2027, 1, 6, 10, 0))
        #expect(draft.problem(now: now) == .endInFuture)
        draft.setEnd(date(cal, 2026, 12, 6, 15, 15))
        #expect(draft.problem(now: now) == .endInFuture)
        draft.setEnd(date(cal, 2026, 12, 6, 15, 14))
        #expect(draft.canSave(now: now))
    }

    @Test func runningEntryKeepsRunning() {
        let running = Entry(typeID: typeID, start: date(cal, 2026, 12, 6, 9, 2))
        var draft = EntryDraft.editing(running, now: now)
        #expect(draft.isRunning)
        #expect(draft.durationSeconds(now: now) == 6 * 3600 + 12 * 60 + 40)
        draft.setStart(date(cal, 2026, 12, 6, 8, 30))
        #expect(draft.updatedEntry()?.end == nil)
        #expect(draft.updatedEntry()?.start == date(cal, 2026, 12, 6, 8, 30))
        draft.setStart(date(cal, 2026, 12, 6, 16, 0))
        #expect(draft.problem(now: now) == .startInFuture)
    }

    @Test func newEntryInTheCurrentWeekEndsNow() {
        let week = HistoryWeek(calendar: cal).week(containing: now)
        let draft = EntryDraft.new(typeID: typeID, week: week, calendar: cal, now: now)
        #expect(draft.isNew && draft.updatedEntry() == nil)
        #expect(draft.end == date(cal, 2026, 12, 6, 15, 14))
        #expect(draft.start == date(cal, 2026, 12, 6, 14, 14))
        #expect(draft.canSave(now: now))
    }

    @Test func newEntryInAnotherWeekUsesItsLastDay() {
        let week = HistoryWeek(calendar: cal).week(containing: date(cal, 2024, 11, 13))
        let draft = EntryDraft.new(typeID: typeID, week: week, calendar: cal, now: now)
        #expect(draft.end == date(cal, 2024, 11, 16, 15, 14))
        #expect(draft.start == date(cal, 2024, 11, 16, 14, 14))
    }

    @Test func draftsSaveThroughTheStore() async throws {
        let store = try Store(location: .inMemory)
        let work = try await store.createType(name: "Work", parentID: nil, colorHex: nil)
        let home = try await store.createType(name: "Home", parentID: nil, colorHex: nil)
        let original = try await store.createEntry(typeID: work.id, start: date(cal, 2026, 12, 1, 9),
                                                   end: date(cal, 2026, 12, 1, 10), comment: "")
        var draft = EntryDraft.editing(original, now: now)
        draft.typeID = home.id
        draft.setEnd(date(cal, 2026, 12, 1, 11, 30))
        draft.comment = "Moved"
        try await store.updateEntry(draft.updatedEntry()!)
        let saved = try await store.entry(id: original.id)
        #expect(saved?.typeID == home.id)
        #expect(saved?.end == date(cal, 2026, 12, 1, 11, 30))
        #expect(saved?.comment == "Moved")

        // The store refuses what the editor would also refuse.
        var backwards = EntryDraft.editing(saved!, now: now)
        backwards.setEnd(date(cal, 2026, 12, 1, 8))
        #expect(!backwards.canSave(now: now))
        await #expect(throws: StoreError.endBeforeStart) { try await store.updateEntry(backwards.updatedEntry()!) }
    }
}

@Suite struct HistoryColumnsTests {
    @Test func columnsFillTheWidthWithFixedTimeColumns() {
        let widths = HistoryColumns.widths(for: 1000)
        #expect(widths.count == 6)
        #expect(Array(widths[1...3]) == [112, 112, 90])
        #expect(widths[5] == 64)
        #expect(abs(widths.reduce(0, +) + 5 * HistoryColumns.spacing - 1000) < 0.001)
        #expect(abs(widths[0] / widths[4] - 0.7) < 0.001)
    }

    @Test func flexibleColumnsNeverGoBelowTheirMinimums() {
        let widths = HistoryColumns.widths(for: 300)
        #expect(widths[0] == HistoryColumns.typeMinimum)
        #expect(widths[4] == HistoryColumns.commentMinimum)
    }
}

/// The screen in a real (off-screen) window, because the failure these tests guard against only
/// happens when SwiftUI updates live views.
@MainActor
@Suite struct HistoryHostedViewTests {
    private func host(_ view: some View) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: -30_000, y: -30_000, width: 1100, height: 800),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view)
        window.orderFrontRegardless()
        return window
    }

    /// Saving, cancelling and deleting all close the editor by clearing the draft. The editor view
    /// is asked for its draft once more on the way out, which crashed the app when the binding
    /// force-unwrapped it.
    @Test func closingTheEditorDoesNotCrash() async throws {
        let store = try Store(location: .inMemory)
        let work = try await store.createType(name: "Work", parentID: nil, colorHex: nil)
        let now = Date()
        let entry = try await store.createEntry(typeID: work.id, start: now.addingTimeInterval(-7200),
                                                end: now.addingTimeInterval(-3600), comment: "")
        let model = AppModel(store: store)
        await model.reload()
        let suite = "HistoryHostedViewTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let state = HistoryScreenState()
        let view = HistoryView()
            .environment(\.historyScreenState, state)
            .appEnvironment(model: model, settings: AppSettings(defaults: defaults),
                            navigation: Navigation(), actions: AppActions())
        let window = host(view)
        defer { window.orderOut(nil) }
        try await Task.sleep(for: .milliseconds(400))

        // An existing entry's editor, inline under its row.
        state.editor = .editing(entry, now: now)
        try await Task.sleep(for: .milliseconds(300))
        state.editor?.comment = "edited"
        try await Task.sleep(for: .milliseconds(100))
        state.editor = nil
        try await Task.sleep(for: .milliseconds(300))

        // The new-entry editor, above the list.
        let week = HistoryWeek(calendar: model.calendar).week(containing: now)
        state.editor = .new(typeID: work.id, week: week, calendar: model.calendar, now: now)
        try await Task.sleep(for: .milliseconds(300))
        state.editor = nil
        try await Task.sleep(for: .milliseconds(300))
        #expect(state.editor == nil)
    }
}
