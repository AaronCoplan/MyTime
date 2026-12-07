import Foundation
import MyTimeCore
import Testing
@testable import MyTimeUI

@MainActor
@Suite struct AppModelTests {
    private static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Chicago")!
        return calendar
    }

    /// A Tuesday afternoon.
    private static let now = calendar.date(from: DateComponents(year: 2026, month: 3, day: 10, hour: 15))!

    private struct Fixture {
        let store: Store
        let model: AppModel
        let work: ActivityType
        let coding: ActivityType
        let house: ActivityType
    }

    private func fixture(now: Date = AppModelTests.now) async throws -> Fixture {
        let store = try Store(location: .inMemory)
        let work = try await store.createType(name: "Work", parentID: nil, colorHex: "#2456C2")
        let coding = try await store.createType(name: "Coding @ Work", parentID: work.id, colorHex: "#E8892A")
        let house = try await store.createType(name: "In House", parentID: nil, colorHex: "#0F8F84")
        let model = AppModel(store: store, calendar: Self.calendar, clock: { now })
        return Fixture(store: store, model: model, work: work, coding: coding, house: house)
    }

    /// Waits for the model to pick up a change it is told about asynchronously.
    private func eventually(_ condition: @MainActor () -> Bool) async -> Bool {
        for _ in 0..<400 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return condition()
    }

    @Test func reloadMirrorsTheStore() async throws {
        let f = try await fixture()
        #expect(f.model.isLoaded == false)
        await f.model.reload()
        #expect(f.model.isLoaded)
        #expect(f.model.displayTypes.map(\.name) == ["Work", "Coding @ Work", "In House"])
        #expect(f.model.running.isEmpty)
        #expect(f.model.latestRunning == nil)
        #expect(f.model.today.start == Self.calendar.startOfDay(for: Self.now))
    }

    @Test func todayHoldsOnlyEntriesThatTouchToday() async throws {
        let f = try await fixture()
        let midnight = Self.calendar.startOfDay(for: Self.now)
        // Yesterday only, across midnight, and this morning.
        _ = try await f.store.createEntry(typeID: f.house.id, start: midnight.addingTimeInterval(-7200),
                                          end: midnight.addingTimeInterval(-3600), comment: "")
        _ = try await f.store.createEntry(typeID: f.house.id, start: midnight.addingTimeInterval(-1800),
                                          end: midnight.addingTimeInterval(1800), comment: "")
        _ = try await f.store.createEntry(typeID: f.work.id, start: midnight.addingTimeInterval(9 * 3600),
                                          end: midnight.addingTimeInterval(10 * 3600), comment: "")
        await f.model.reload()
        #expect(f.model.todayEntries.count == 2)
        let summary = f.model.todaySummary(now: Self.now)
        #expect(summary.rollupSeconds[f.house.id] == 1800)
        #expect(summary.rollupSeconds[f.work.id] == 3600)
        #expect(summary.trackedSeconds == 5400)
    }

    @Test func startedModelFollowsChangesMadeElsewhere() async throws {
        let f = try await fixture()
        f.model.start()
        #expect(await eventually { f.model.isLoaded })
        let before = f.model.revision

        try await f.store.startTimer(typeID: f.house.id, at: Self.now.addingTimeInterval(-600), exclusive: false)
        #expect(await eventually { f.model.runningEntry(for: f.house.id) != nil })
        #expect(f.model.revision > before)
    }

    @Test func togglingAChildStartsItsParentAndTheChildIsTheLatest() async throws {
        let f = try await fixture()
        f.model.start()
        #expect(await eventually { f.model.isLoaded })

        f.model.toggle(f.coding.id)
        #expect(await eventually { f.model.running.count == 2 })
        #expect(f.model.runningEntry(for: f.work.id) != nil)
        // Both started at the same instant; the child is the more specific answer.
        #expect(f.model.latestRunning?.type.id == f.coding.id)

        f.model.toggle(f.work.id)
        #expect(await eventually { f.model.running.isEmpty })
    }

    @Test func exclusiveToggleStopsEverythingElse() async throws {
        let f = try await fixture()
        f.model.start()
        #expect(await eventually { f.model.isLoaded })
        try await f.store.startTimer(typeID: f.coding.id, at: Self.now.addingTimeInterval(-900), exclusive: false)
        #expect(await eventually { f.model.running.count == 2 })

        f.model.toggle(f.house.id, exclusive: true)
        #expect(await eventually { f.model.running.map(\.typeID) == [f.house.id] })
    }

    @Test func stopAllStopsEveryTimer() async throws {
        let f = try await fixture()
        f.model.start()
        try await f.store.startTimer(typeID: f.coding.id, at: Self.now.addingTimeInterval(-900), exclusive: false)
        try await f.store.startTimer(typeID: f.house.id, at: Self.now.addingTimeInterval(-300), exclusive: false)
        #expect(await eventually { f.model.running.count == 3 })

        f.model.stopAll()
        #expect(await eventually { f.model.running.isEmpty })
    }

    @Test func theLatestTimerIsTheOneStartedLast() async throws {
        let f = try await fixture()
        try await f.store.startTimer(typeID: f.coding.id, at: Self.now.addingTimeInterval(-900), exclusive: false)
        try await f.store.startTimer(typeID: f.house.id, at: Self.now.addingTimeInterval(-300), exclusive: false)
        await f.model.reload()
        #expect(f.model.latestRunning?.type.id == f.house.id)
    }

    @Test func aFailedWriteBecomesAnAlertAndReturnsNothing() async throws {
        let f = try await fixture()
        #expect(f.model.alert == nil)
        let created = await f.model.attempt { try await $0.createType(name: "work", parentID: nil, colorHex: "#2456C2") }
        #expect(created == nil)
        #expect(f.model.alert != nil)
    }

    @Test func aSuccessfulWriteReturnsItsResultWithoutAnAlert() async throws {
        let f = try await fixture()
        let created = await f.model.attempt { try await $0.createType(name: "Reading", parentID: nil, colorHex: "#7A4FC4") }
        #expect(created?.name == "Reading")
        #expect(f.model.alert == nil)
    }
}
