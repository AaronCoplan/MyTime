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

    /// The timer paths keep dropping zero-length entries; compare
    /// `StoreEntryTests.endingAParentEarlierKeepsALaterChildSessionAndDeletesNothing`.
    @Test func stoppingAParentStillDropsAChildThatWouldLastZeroSeconds() async throws {
        try await store.startTimer(typeID: work.id, at: t(0), exclusive: false)
        try await store.startTimer(typeID: coding.id, at: t(300), exclusive: false)
        try await store.stopTimer(typeID: work.id, at: t(300))
        #expect(try await running().isEmpty)
        #expect(try await store.allEntries().map(\.typeID) == [work.id])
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

/// "A running child implies a running parent" and "no archived type runs", restored or enforced
/// at the end of every write outside the timer paths. The rules are checked after every step.
@Suite struct StoreLinkedTimerRuleTests {
    let store: Store
    let work: ActivityType
    let coding: ActivityType
    let home: ActivityType

    init() async throws {
        store = try Store(location: .inMemory)
        work = try await store.createType(name: "Work", parentID: nil, colorHex: nil)
        coding = try await store.createType(name: "Coding", parentID: work.id, colorHex: nil)
        home = try await store.createType(name: "Home", parentID: nil, colorHex: nil)
    }

    private func running() async throws -> [UUID: Date] {
        Dictionary(uniqueKeysWithValues: try await store.runningEntries().map { ($0.typeID, $0.start) })
    }

    @Test func creatingARunningChildEntryStartsItsParentAtTheChildsStart() async throws {
        _ = try await store.createEntry(typeID: coding.id, start: t(50), end: nil, comment: "")
        try await expectTimerRules(store)
        #expect(try await running() == [work.id: t(50), coding.id: t(50)])
    }

    @Test func reopeningAChildEntryStartsItsParent() async throws {
        var entry = try await store.createEntry(typeID: coding.id, start: t(0), end: t(60), comment: "")
        try await expectTimerRules(store)
        entry.end = nil
        try await store.updateEntry(entry)
        try await expectTimerRules(store)
        #expect(try await running() == [work.id: t(0), coding.id: t(0)])
    }

    @Test func retypingTheRunningParentEntryRestartsTheParentFromTheChild() async throws {
        try await store.startTimer(typeID: work.id, at: t(0), exclusive: false)
        try await store.startTimer(typeID: coding.id, at: t(100), exclusive: false)
        try await expectTimerRules(store)
        var parent = try #require(try await store.runningEntries().first { $0.typeID == work.id })
        parent.typeID = home.id
        try await store.updateEntry(parent)
        try await expectTimerRules(store)
        #expect(try await running() == [home.id: t(0), work.id: t(100), coding.id: t(100)])
    }

    @Test func deletingTheRunningParentEntryRestartsTheParentFromTheEarliestChild() async throws {
        let meetings = try await store.createType(name: "Meetings", parentID: work.id, colorHex: nil)
        try await store.startTimer(typeID: work.id, at: t(0), exclusive: false)
        try await store.startTimer(typeID: meetings.id, at: t(200), exclusive: false)
        try await store.startTimer(typeID: coding.id, at: t(100), exclusive: false)
        try await expectTimerRules(store)
        let parent = try #require(try await store.runningEntries().first { $0.typeID == work.id })
        try await store.deleteEntry(id: parent.id)
        try await expectTimerRules(store)
        #expect(try await running() == [work.id: t(100), coding.id: t(100), meetings.id: t(200)])
    }

    @Test func movingARunningTypeUnderAnIdleParentStartsTheParent() async throws {
        try await store.startTimer(typeID: home.id, at: t(30), exclusive: false)
        try await store.setTypeParent(id: home.id, parentID: work.id)
        try await expectTimerRules(store)
        #expect(try await running() == [work.id: t(30), home.id: t(30)])
    }

    @Test func mergingARunningTypeIntoAChildStartsTheChildsParent() async throws {
        try await store.startTimer(typeID: home.id, at: t(30), exclusive: false)
        try await store.mergeType(home.id, into: coding.id, at: t(100))
        try await expectTimerRules(store)
        #expect(try await running() == [work.id: t(30), coding.id: t(30)])
    }

    @Test func mergingARunningTypeIntoAnArchivedOneIsRefused() async throws {
        let old = try await store.createType(name: "Old", parentID: nil, colorHex: nil)
        try await store.archiveType(id: old.id, at: t(0))
        try await store.startTimer(typeID: home.id, at: t(30), exclusive: false)
        await #expect(throws: StoreError.typeIsArchived(old.id)) {
            try await store.mergeType(home.id, into: old.id, at: t(100))
        }
        try await expectTimerRules(store)
        #expect(try await running() == [home.id: t(30)])
        #expect(try await store.allTypes().contains { $0.id == home.id })

        // With nothing running, merging into an archived type is fine.
        try await store.stopTimer(typeID: home.id, at: t(60))
        try await store.mergeType(home.id, into: old.id, at: t(100))
        try await expectTimerRules(store)
        #expect(try await store.allEntries().map(\.typeID) == [old.id])
    }

    @Test func undoingAnImportWhoseEntryWasReopenedRestartsTheParent() async throws {
        let imp = ATimeLoggerImport(
            fileName: "x.csv", fileSHA256: "ff", lineCount: 2,
            types: [.init(name: "Work", entryCount: 1, totalSeconds: 100, suggestedParentName: nil)],
            entries: [.init(typeName: "Work", start: t(0), end: t(100), comment: "")],
            firstDay: nil, lastDay: nil, crossMidnightCount: 0, dateMismatchCount: 0)
        let batch = try await store.applyATimeLoggerImport(imp, parents: [:], at: t(1000))
        var imported = try #require(try await store.allEntries().first)
        imported.end = nil
        try await store.updateEntry(imported)
        try await store.startTimer(typeID: coding.id, at: t(500), exclusive: false)
        try await expectTimerRules(store)
        try await store.undoImport(batchID: batch.id)
        try await expectTimerRules(store)
        #expect(try await running() == [work.id: t(500), coding.id: t(500)])
    }
}
