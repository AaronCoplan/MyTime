import Foundation
import Testing
@testable import MyTimeCore

@Suite struct StoreEntryTests {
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

    @Test func createAndReadBack() async throws {
        let entry = try await store.createEntry(typeID: home.id, start: t(0).addingTimeInterval(0.4),
                                                end: t(90).addingTimeInterval(0.6), comment: "dishes, \"laundry\"")
        #expect(entry.start == t(0))
        #expect(entry.end == t(90))
        #expect(!entry.approximate)
        #expect(try await store.entry(id: entry.id) == entry)
        #expect(try await store.entry(id: UUID()) == nil)
    }

    @Test func createRefusesBadEntries() async throws {
        await #expect(throws: StoreError.endBeforeStart) {
            try await store.createEntry(typeID: home.id, start: t(10), end: t(5), comment: "")
        }
        let missing = UUID()
        await #expect(throws: StoreError.typeNotFound(missing)) {
            try await store.createEntry(typeID: missing, start: t(0), end: t(5), comment: "")
        }
        _ = try await store.createEntry(typeID: home.id, start: t(0), end: nil, comment: "")
        await #expect(throws: StoreError.typeAlreadyRunning(home.id)) {
            try await store.createEntry(typeID: home.id, start: t(10), end: nil, comment: "")
        }
    }

    @Test func allEntriesAreOldestFirst() async throws {
        let late = try await store.createEntry(typeID: home.id, start: t(100), end: t(200), comment: "")
        let early = try await store.createEntry(typeID: home.id, start: t(0), end: t(50), comment: "")
        #expect(try await store.allEntries().map(\.id) == [early.id, late.id])
    }

    @Test func overlappingIsHalfOpenAndRunningEntriesExtendForever() async throws {
        let before = try await store.createEntry(typeID: home.id, start: t(0), end: t(100), comment: "")
        let across = try await store.createEntry(typeID: home.id, start: t(150), end: t(250), comment: "")
        let after = try await store.createEntry(typeID: home.id, start: t(300), end: t(400), comment: "")
        let running = try await store.createEntry(typeID: work.id, start: t(50), end: nil, comment: "")
        let range = DateInterval(start: t(100), end: t(300))
        let ids = try await store.entries(overlapping: range).map(\.id)
        #expect(ids == [running.id, across.id])
        #expect(!ids.contains(before.id) && !ids.contains(after.id))
        let far = DateInterval(start: t(10_000), end: t(20_000))
        #expect(try await store.entries(overlapping: far).map(\.id) == [running.id])
        // Fractional bounds still find entries touching the partial seconds.
        let fractional = DateInterval(start: t(99).addingTimeInterval(0.5), end: t(150).addingTimeInterval(0.5))
        #expect(Set(try await store.entries(overlapping: fractional).map(\.id)) == [before.id, across.id, running.id])
    }

    @Test func updateWritesEveryEditableField() async throws {
        var entry = try await store.createEntry(typeID: home.id, start: t(0), end: t(10), comment: "a")
        entry.typeID = work.id
        entry.start = t(5)
        entry.end = t(20)
        entry.comment = "b"
        entry.approximate = true
        try await store.updateEntry(entry)
        #expect(try await store.entry(id: entry.id) == entry)
    }

    @Test func updateRefusesBadValues() async throws {
        var entry = try await store.createEntry(typeID: home.id, start: t(0), end: t(10), comment: "")
        entry.end = t(-1)
        await #expect(throws: StoreError.endBeforeStart) { try await store.updateEntry(entry) }
        _ = try await store.createEntry(typeID: home.id, start: t(20), end: nil, comment: "")
        entry.end = nil
        await #expect(throws: StoreError.typeAlreadyRunning(home.id)) { try await store.updateEntry(entry) }
        let ghost = Entry(typeID: home.id, start: t(0), end: t(1))
        await #expect(throws: StoreError.entryNotFound(ghost.id)) { try await store.updateEntry(ghost) }
    }

    @Test func endingARunningParentEndsItsRunningChildren() async throws {
        try await store.startTimer(typeID: coding.id, at: t(100), exclusive: false)
        var parent = try #require(try await store.runningEntries().first { $0.typeID == work.id })
        parent.end = t(500)
        try await store.updateEntry(parent)
        #expect(try await store.runningEntries().isEmpty)
        let child = try #require(try await store.allEntries().first { $0.typeID == coding.id })
        #expect(child.end == t(500))
    }

    @Test func childEndIsNeverBeforeItsStart() async throws {
        try await store.startTimer(typeID: work.id, at: t(0), exclusive: false)
        try await store.startTimer(typeID: coding.id, at: t(300), exclusive: false)
        try await store.startTimer(typeID: home.id, at: t(300), exclusive: false)
        var parent = try #require(try await store.runningEntries().first { $0.typeID == work.id })
        parent.end = t(200)
        try await store.updateEntry(parent)
        // The child would end at max(300, 200) = its start, zero seconds, so it is removed;
        // the unrelated Home timer is untouched.
        #expect(try await store.runningEntries().map(\.typeID) == [home.id])
        #expect(try await store.allEntries().contains { $0.typeID == coding.id } == false)
    }

    @Test func deleteEntry() async throws {
        let entry = try await store.createEntry(typeID: home.id, start: t(0), end: t(10), comment: "")
        try await store.deleteEntry(id: entry.id)
        #expect(try await store.allEntries().isEmpty)
        await #expect(throws: StoreError.entryNotFound(entry.id)) { try await store.deleteEntry(id: entry.id) }
    }
}
