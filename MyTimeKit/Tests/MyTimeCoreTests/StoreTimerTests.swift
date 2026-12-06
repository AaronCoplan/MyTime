import Foundation
import Testing
@testable import MyTimeCore

@Suite struct StoreTimerTests {
    let store: Store
    let work: ActivityType
    let coding: ActivityType
    let meetings: ActivityType
    let home: ActivityType

    init() async throws {
        store = try Store(location: .inMemory)
        work = try await store.createType(name: "Work", parentID: nil, colorHex: nil)
        coding = try await store.createType(name: "Coding", parentID: work.id, colorHex: nil)
        meetings = try await store.createType(name: "Meetings", parentID: work.id, colorHex: nil)
        home = try await store.createType(name: "Home", parentID: nil, colorHex: nil)
    }

    private func running() async throws -> [UUID: Date] {
        Dictionary(uniqueKeysWithValues: try await store.runningEntries().map { ($0.typeID, $0.start) })
    }

    @Test func startingAChildStartsItsParentAtTheSameInstant() async throws {
        try await store.startTimer(typeID: coding.id, at: t(10), exclusive: false)
        #expect(try await running() == [work.id: t(10), coding.id: t(10)])
    }

    @Test func startingAChildLeavesARunningParentAlone() async throws {
        try await store.startTimer(typeID: work.id, at: t(0), exclusive: false)
        try await store.startTimer(typeID: coding.id, at: t(10), exclusive: false)
        #expect(try await running() == [work.id: t(0), coding.id: t(10)])
    }

    @Test func startingARunningTypeChangesNothing() async throws {
        try await store.startTimer(typeID: home.id, at: t(0), exclusive: false)
        try await store.startTimer(typeID: home.id, at: t(50), exclusive: false)
        #expect(try await running() == [home.id: t(0)])
        #expect(try await store.allEntries().count == 1)
    }

    @Test func startTimesAreWholeSeconds() async throws {
        try await store.startTimer(typeID: home.id, at: t(0).addingTimeInterval(0.75), exclusive: false)
        #expect(try await running() == [home.id: t(0)])
    }

    @Test func stoppingAParentStopsItsChildrenAtTheSameInstant() async throws {
        try await store.startTimer(typeID: coding.id, at: t(0), exclusive: false)
        try await store.startTimer(typeID: meetings.id, at: t(30), exclusive: false)
        try await store.startTimer(typeID: home.id, at: t(40), exclusive: false)
        try await store.stopTimer(typeID: work.id, at: t(100))
        #expect(try await running() == [home.id: t(40)])
        let ends = try await store.allEntries().filter { $0.typeID != home.id }.map(\.end)
        #expect(ends == [t(100), t(100), t(100)])
    }

    @Test func stoppingAChildLeavesItsParentRunning() async throws {
        try await store.startTimer(typeID: coding.id, at: t(0), exclusive: false)
        try await store.stopTimer(typeID: coding.id, at: t(60))
        #expect(try await running() == [work.id: t(0)])
    }

    @Test func stoppingAnIdleTypeDoesNothing() async throws {
        try await store.stopTimer(typeID: home.id, at: t(0))
        #expect(try await store.allEntries().isEmpty)
        await #expect(throws: StoreError.self) { try await store.stopTimer(typeID: UUID(), at: t(0)) }
    }

    @Test func aZeroLengthStopDeletesTheEntry() async throws {
        try await store.startTimer(typeID: home.id, at: t(10), exclusive: false)
        try await store.stopTimer(typeID: home.id, at: t(10).addingTimeInterval(0.9))
        #expect(try await store.allEntries().isEmpty)
    }

    @Test func stopNeverEndsBeforeTheStart() async throws {
        try await store.startTimer(typeID: home.id, at: t(10), exclusive: false)
        try await store.startTimer(typeID: work.id, at: t(0), exclusive: false)
        // A stop instant before the start clamps to the start, which is zero length, so it goes.
        try await store.stopTimer(typeID: home.id, at: t(5))
        #expect(try await running() == [work.id: t(0)])
        #expect(try await store.allEntries().count == 1)
    }

    @Test func exclusiveStartStopsEverythingButTheTypeAndItsParent() async throws {
        try await store.startTimer(typeID: home.id, at: t(0), exclusive: false)
        try await store.startTimer(typeID: meetings.id, at: t(10), exclusive: false)
        try await store.startTimer(typeID: coding.id, at: t(20), exclusive: true)
        #expect(try await running() == [work.id: t(10), coding.id: t(20)])
        let stopped = try await store.allEntries().filter { !$0.isRunning }
        #expect(Set(stopped.map(\.typeID)) == [home.id, meetings.id])
        #expect(stopped.allSatisfy { $0.end == t(20) })
    }

    @Test func exclusiveStartOfAParentStopsItsRunningChildren() async throws {
        try await store.startTimer(typeID: coding.id, at: t(0), exclusive: false)
        try await store.startTimer(typeID: work.id, at: t(30), exclusive: true)
        #expect(try await running() == [work.id: t(0)])
    }

    @Test func startingAnArchivedTypeIsRefused() async throws {
        try await store.archiveType(id: home.id, at: t(0))
        await #expect(throws: StoreError.typeIsArchived(home.id)) {
            try await store.startTimer(typeID: home.id, at: t(10), exclusive: false)
        }
        await #expect(throws: StoreError.typeIsArchived(home.id)) {
            try await store.toggleTimer(typeID: home.id, at: t(10), exclusive: false)
        }
    }

    @Test func toggleStartsThenStops() async throws {
        try await store.toggleTimer(typeID: coding.id, at: t(0), exclusive: false)
        #expect(try await running() == [work.id: t(0), coding.id: t(0)])
        try await store.toggleTimer(typeID: coding.id, at: t(30), exclusive: false)
        #expect(try await running() == [work.id: t(0)])
        try await store.toggleTimer(typeID: work.id, at: t(60), exclusive: false)
        #expect(try await running().isEmpty)
    }

    @Test func exclusiveToggleOfARunningTypeKeepsItAndStopsOthers() async throws {
        try await store.startTimer(typeID: coding.id, at: t(0), exclusive: false)
        try await store.startTimer(typeID: meetings.id, at: t(5), exclusive: false)
        try await store.startTimer(typeID: home.id, at: t(10), exclusive: false)
        try await store.toggleTimer(typeID: coding.id, at: t(60), exclusive: true)
        #expect(try await running() == [work.id: t(0), coding.id: t(0)])
    }

    @Test func exclusiveToggleOfAnIdleTypeStartsItExclusively() async throws {
        try await store.startTimer(typeID: home.id, at: t(0), exclusive: false)
        try await store.toggleTimer(typeID: coding.id, at: t(60), exclusive: true)
        #expect(try await running() == [work.id: t(60), coding.id: t(60)])
    }

    @Test func stopAllEndsEveryRunningEntry() async throws {
        try await store.startTimer(typeID: coding.id, at: t(0), exclusive: false)
        try await store.startTimer(typeID: home.id, at: t(100), exclusive: false)
        try await store.stopAllTimers(at: t(100))
        #expect(try await running().isEmpty)
        // Home would have lasted zero seconds.
        #expect(try await store.allEntries().map(\.typeID).sorted { $0.uuidString < $1.uuidString }
                == [work.id, coding.id].sorted { $0.uuidString < $1.uuidString })
    }
}
