import Foundation
import MyTimeCore
import Testing
@testable import MyTimeUI

private func newYork() -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "America/New_York")!
    calendar.locale = Locale(identifier: "en_US")
    calendar.firstWeekday = 1
    return calendar
}

private func at(_ cal: Calendar, _ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
    cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
}

/// An app model over an in-memory store, on a fixed clock: Sunday 6 December 2026, 3:14 PM.
@MainActor
private struct Fixture {
    let cal = newYork()
    let store: Store
    let model: AppModel
    let work: ActivityType
    let coding: ActivityType
    let home: ActivityType
    var now: Date { model.now() }
    var thisWeek: DateInterval { HistoryWeek(calendar: cal).week(containing: now) }

    init() async throws {
        store = try Store(location: .inMemory)
        let cal = self.cal
        let clock = at(cal, 2026, 12, 6, 15, 14)
        model = AppModel(store: store, calendar: cal, clock: { clock })
        work = try await store.createType(name: "Work", parentID: nil, colorHex: nil)
        coding = try await store.createType(name: "Coding", parentID: work.id, colorHex: nil)
        home = try await store.createType(name: "Home", parentID: nil, colorHex: nil)
        await model.reload()
    }

    func add(_ type: ActivityType, _ start: Date, _ end: Date?) async throws -> Entry {
        if let end {
            return try await store.createEntry(typeID: type.id, start: start, end: end, comment: "")
        }
        try await store.startTimer(typeID: type.id, at: start, exclusive: false)
        return try await store.runningEntries().first { $0.typeID == type.id }!
    }
}

@MainActor
@Suite struct HistoryScreenStateTests {
    @Test func savingCreatesUpdatesAndClosesTheEditor() async throws {
        let f = try await Fixture()
        let state = HistoryScreenState()
        state.editor = .new(typeID: f.home.id, week: f.thisWeek, calendar: f.cal, now: f.now)
        state.editor?.comment = " Dishes "
        let start = await state.save(model: f.model)
        #expect(start == at(f.cal, 2026, 12, 6, 14, 14))
        #expect(state.editor == nil)
        let created = try await f.store.allEntries()
        #expect(created.count == 1)
        #expect(created.first?.comment == "Dishes")

        state.editor = .editing(created[0], now: f.now)
        state.editor?.setEnd(at(f.cal, 2026, 12, 6, 15, 0))
        #expect(await state.save(model: f.model) != nil)
        #expect(try await f.store.entry(id: created[0].id)?.end == at(f.cal, 2026, 12, 6, 15, 0))
    }

    @Test func aRefusedSaveKeepsTheEditorOpen() async throws {
        let f = try await Fixture()
        let earlier = try await f.add(f.home, at(f.cal, 2026, 12, 6, 9), at(f.cal, 2026, 12, 6, 10))
        let state = HistoryScreenState()
        // The draft is valid, so make the store refuse it: the entry is deleted behind the editor's back.
        state.editor = .editing(earlier, now: f.now)
        state.editor?.comment = "Changed"
        try await f.store.deleteEntry(id: earlier.id)
        #expect(await state.save(model: f.model) == nil)
        #expect(state.editor?.comment == "Changed")
        #expect(f.model.alert != nil)
        #expect(!state.isSaving)
    }

    @Test func anInvalidDraftIsNotSaved() async throws {
        let f = try await Fixture()
        let entry = try await f.add(f.home, at(f.cal, 2026, 12, 6, 9), at(f.cal, 2026, 12, 6, 10))
        let state = HistoryScreenState()
        state.editor = .editing(entry, now: f.now)
        state.editor?.setEnd(at(f.cal, 2026, 12, 6, 8))
        #expect(await state.save(model: f.model) == nil)
        #expect(state.editor != nil)
        #expect(try await f.store.entry(id: entry.id)?.end == at(f.cal, 2026, 12, 6, 10))
    }

    @Test func deletingRemovesTheEntryAndClosesTheEditor() async throws {
        let f = try await Fixture()
        let entry = try await f.add(f.home, at(f.cal, 2026, 12, 6, 9), at(f.cal, 2026, 12, 6, 10))
        let state = HistoryScreenState()
        state.editor = .editing(entry, now: f.now)
        #expect(await state.deleteEditedEntry(model: f.model))
        #expect(state.editor == nil)
        #expect(try await f.store.entry(id: entry.id) == nil)
        // Nothing open: nothing to delete, and no alert.
        #expect(!(await state.deleteEditedEntry(model: f.model)))
        #expect(f.model.alert == nil)
    }

    @Test func aTimerStoppedWhileEditingIsNotRestartedBySave() async throws {
        let f = try await Fixture()
        let running = try await f.add(f.work, at(f.cal, 2026, 12, 6, 9, 2), nil)
        let state = HistoryScreenState()
        state.editor = .editing(running, now: f.now)
        state.editor?.comment = "Planning"

        // Stopped from the panel while the editor is open; History reloads.
        try await f.store.stopTimer(typeID: f.work.id, at: at(f.cal, 2026, 12, 6, 15))
        await f.model.reload()
        await state.load(model: f.model, week: f.thisWeek)
        #expect(state.editor?.isRunning == false)
        #expect(state.editor?.comment == "Planning")

        #expect(await state.save(model: f.model) != nil)
        let saved = try await f.store.entry(id: running.id)
        #expect(saved?.end == at(f.cal, 2026, 12, 6, 15))
        #expect(saved?.comment == "Planning")
        #expect(try await f.store.runningEntries().isEmpty)
    }

    @Test func loadClosesTheEditorWhenItsEntryIsGone() async throws {
        let f = try await Fixture()
        let entry = try await f.add(f.home, at(f.cal, 2026, 12, 6, 9), at(f.cal, 2026, 12, 6, 10))
        let state = HistoryScreenState()
        state.editor = .editing(entry, now: f.now)
        try await f.store.deleteEntry(id: entry.id)
        await state.load(model: f.model, week: f.thisWeek)
        #expect(state.editor == nil)
    }

    @Test func changingTheFilterClosesTheEditor() async throws {
        let f = try await Fixture()
        let entry = try await f.add(f.home, at(f.cal, 2026, 12, 6, 9), at(f.cal, 2026, 12, 6, 10))
        let state = HistoryScreenState()
        state.editor = .editing(entry, now: f.now)
        state.filter = HistoryFilter(typeID: f.work.id)
        #expect(state.editor == nil)
    }

    @Test func emptyWeekFindsTheLatestEntriesForTheFilter() async throws {
        let f = try await Fixture()
        _ = try await f.add(f.coding, at(f.cal, 2024, 11, 13, 9), at(f.cal, 2024, 11, 13, 10))
        _ = try await f.add(f.home, at(f.cal, 2025, 3, 4, 9), at(f.cal, 2025, 3, 4, 10))
        _ = try await f.add(f.home, at(f.cal, 2026, 1, 6, 9), at(f.cal, 2026, 1, 6, 10))
        let june = HistoryWeek(calendar: f.cal).week(containing: at(f.cal, 2025, 6, 11))
        let state = HistoryScreenState()

        await state.load(model: f.model, week: june)
        #expect(state.latestEntryDate == at(f.cal, 2025, 3, 4, 9))

        state.filter = HistoryFilter(typeID: f.work.id)  // includes its child, Coding
        await state.load(model: f.model, week: june)
        #expect(state.latestEntryDate == at(f.cal, 2024, 11, 13, 9))

        let beforeEverything = HistoryWeek(calendar: f.cal).week(containing: at(f.cal, 2020, 1, 1))
        state.filter = HistoryFilter()
        await state.load(model: f.model, week: beforeEverything)
        #expect(state.latestEntryDate == at(f.cal, 2024, 11, 13, 9))
    }

    @Test func aFutureWeekIsEmptyEvenWithATimerRunning() async throws {
        let f = try await Fixture()
        _ = try await f.add(f.work, at(f.cal, 2026, 12, 6, 9), nil)
        let nextWeek = HistoryWeek(calendar: f.cal).week(1, from: f.thisWeek)
        let state = HistoryScreenState()
        await state.load(model: f.model, week: nextWeek)
        #expect(HistoryGrouping.days(entries: state.entries, types: f.model.types, filter: state.filter,
                                     week: nextWeek, calendar: f.cal, now: f.now).isEmpty)
        #expect(state.latestEntryDate == at(f.cal, 2026, 12, 6, 9))
    }

    @Test func aFilterOnADeletedTypeIsDropped() async throws {
        let f = try await Fixture()
        let temporary = try await f.store.createType(name: "Temporary", parentID: nil, colorHex: nil)
        await f.model.reload()
        let state = HistoryScreenState()
        state.filter = HistoryFilter(typeID: temporary.id)
        try await f.store.deleteType(id: temporary.id)
        await f.model.reload()
        await state.load(model: f.model, week: f.thisWeek)
        #expect(state.filter.typeID == nil)
    }
}

@Suite struct HistoryFixesTests {
    let cal = newYork()

    @Test func rebasingKeepsTheUsersChangesAndTakesTheRest() {
        let typeID = UUID()
        let other = UUID()
        let old = Entry(typeID: typeID, start: at(cal, 2026, 12, 6, 9), end: at(cal, 2026, 12, 6, 10), comment: "a")
        var draft = EntryDraft.editing(old, now: at(cal, 2026, 12, 6, 15))
        draft.typeID = other
        var fresh = old
        fresh.start = at(cal, 2026, 12, 6, 8)
        fresh.end = at(cal, 2026, 12, 6, 11)
        fresh.comment = "b"
        let rebased = draft.rebased(onto: fresh)
        #expect(rebased.typeID == other)
        #expect(rebased.start == fresh.start)
        #expect(rebased.end == fresh.end)
        #expect(rebased.comment == "b")
        #expect(rebased.original == fresh)
        #expect(rebased.hasSameTarget(as: draft))
    }

    @Test func newEntryJustAfterTheWeekBeginsStaysInTheWeek() {
        let now = at(cal, 2026, 12, 6, 0, 30)  // Sunday, the first day of the week
        let week = HistoryWeek(calendar: cal).week(containing: now)
        let draft = EntryDraft.new(typeID: UUID(), week: week, calendar: cal, now: now)
        #expect(draft.start == week.start)
        #expect(draft.end == now)
    }

    @Test func approximateTimeCarriedPastMidnightMarksTheNextDay() {
        let type = ActivityType(name: "Work", colorHex: "#2456C2")
        let late = Entry(typeID: type.id, start: at(cal, 2024, 11, 12, 23), end: at(cal, 2024, 11, 13, 1), approximate: true)
        let week = HistoryWeek(calendar: cal).week(containing: at(cal, 2024, 11, 13))
        let days = HistoryGrouping.days(entries: [late], types: [type], filter: HistoryFilter(), week: week,
                                        calendar: cal, now: at(cal, 2026, 12, 6))
        #expect(days.map(\.hasApproximate) == [true, true])
        #expect(days.map { $0.rows.count } == [0, 1])
    }

    @Test func runningEntryFromAnEarlierWeekFillsEachDayUpToToday() {
        let type = ActivityType(name: "Work", colorHex: "#2456C2")
        let running = Entry(typeID: type.id, start: at(cal, 2026, 12, 3, 9))
        let now = at(cal, 2026, 12, 8, 12)  // Tuesday
        let week = HistoryWeek(calendar: cal).week(containing: now)
        let days = HistoryGrouping.days(entries: [running], types: [type], filter: HistoryFilter(), week: week,
                                        calendar: cal, now: now)
        #expect(days.map(\.interval.start) == [at(cal, 2026, 12, 8), at(cal, 2026, 12, 7), at(cal, 2026, 12, 6)])
        #expect(days.allSatisfy { $0.rows.isEmpty })
    }

    @Test func entryCrossingTheEndOfTheWeekIsListedOnItsLastDay() {
        let type = ActivityType(name: "Work", colorHex: "#2456C2")
        let late = Entry(typeID: type.id, start: at(cal, 2026, 11, 28, 23), end: at(cal, 2026, 11, 29, 1))
        let week = HistoryWeek(calendar: cal).week(containing: at(cal, 2026, 11, 25))
        let days = HistoryGrouping.days(entries: [late], types: [type], filter: HistoryFilter(), week: week,
                                        calendar: cal, now: at(cal, 2026, 12, 6))
        #expect(days.map(\.interval.start) == [at(cal, 2026, 11, 28)])
        #expect(days.first?.rows == [late])
        let total = HistoryGrouping.timeline(for: days[0].interval, entries: [late], types: [type],
                                             filter: HistoryFilter(), calendar: cal, now: at(cal, 2026, 12, 6))
        #expect(total.totalSeconds == 3600)
    }

    @Test func groupingFollowsAMondayFirstCalendar() {
        var monday = cal
        monday.firstWeekday = 2
        let type = ActivityType(name: "Work", colorHex: "#2456C2")
        let sunday = Entry(typeID: type.id, start: at(cal, 2026, 12, 6, 9), end: at(cal, 2026, 12, 6, 10))
        let week = HistoryWeek(calendar: monday).week(containing: at(cal, 2026, 12, 6))
        #expect(week.start == at(cal, 2026, 11, 30))
        let days = HistoryGrouping.days(entries: [sunday], types: [type], filter: HistoryFilter(), week: week,
                                        calendar: monday, now: at(cal, 2026, 12, 6, 15))
        #expect(days.map(\.interval.start) == [at(cal, 2026, 12, 6)])
    }

    @Test func longDaylightSavingDayTotalsAllItsHours() {
        let type = ActivityType(name: "Work", colorHex: "#2456C2")
        let day = cal.dateInterval(of: .day, for: at(cal, 2026, 11, 1, 12))!
        let allDay = Entry(typeID: type.id, start: day.start, end: day.end)
        let timeline = HistoryGrouping.timeline(for: day, entries: [allDay], types: [type], filter: HistoryFilter(),
                                                calendar: cal, now: at(cal, 2026, 12, 6))
        #expect(timeline.totalSeconds == 25 * 3600)
        let text = HistoryWeek(calendar: cal).endTime(day.end, start: day.start, approximate: false)
        #expect(text.hasSuffix("+1"))
    }
}
