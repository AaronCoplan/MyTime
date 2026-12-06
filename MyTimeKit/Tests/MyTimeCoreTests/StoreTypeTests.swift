import Foundation
import Testing
@testable import MyTimeCore

@Suite struct StoreTypeTests {
    let store: Store

    init() throws { store = try Store(location: .inMemory) }

    @Test func createTrimsNamesAndAssignsPaletteColorsAndOrder() async throws {
        let work = try await store.createType(name: "  Work ", parentID: nil, colorHex: nil)
        let home = try await store.createType(name: "Home", parentID: nil, colorHex: nil)
        let custom = try await store.createType(name: "Gym", parentID: nil, colorHex: "#abcdef")
        #expect(work.name == "Work")
        #expect(work.colorHex == TypePalette.colors[0].hex)
        #expect(home.colorHex == TypePalette.colors[1].hex)
        #expect(custom.colorHex == "#ABCDEF")
        #expect([work.sortOrder, home.sortOrder, custom.sortOrder] == [0, 1, 2] as [Int])
        #expect(Set(try await store.allTypes()) == [work, home, custom])
    }

    @Test func childGoesLastAmongItsSiblings() async throws {
        let work = try await store.createType(name: "Work", parentID: nil, colorHex: nil)
        let a = try await store.createType(name: "Coding", parentID: work.id, colorHex: nil)
        let b = try await store.createType(name: "Meetings", parentID: work.id, colorHex: nil)
        #expect(a.parentID == work.id)
        #expect([a.sortOrder, b.sortOrder] == [0, 1] as [Int])
    }

    @Test func invalidNamesAndColorsAreRefused() async throws {
        _ = try await store.createType(name: "Work", parentID: nil, colorHex: nil)
        await #expect(throws: StoreError.emptyTypeName) { try await store.createType(name: " \n", parentID: nil, colorHex: nil) }
        await #expect(throws: StoreError.duplicateTypeName("work")) {
            try await store.createType(name: "work", parentID: nil, colorHex: nil)
        }
        // Unicode case folding, which SQLite's NOCASE does not do.
        _ = try await store.createType(name: "Café", parentID: nil, colorHex: nil)
        await #expect(throws: StoreError.duplicateTypeName("CAFÉ")) {
            try await store.createType(name: "CAFÉ", parentID: nil, colorHex: nil)
        }
        await #expect(throws: StoreError.invalidColor("blue")) {
            try await store.createType(name: "X", parentID: nil, colorHex: "blue")
        }
        await #expect(throws: StoreError.invalidColor("#12345G")) {
            try await store.createType(name: "X", parentID: nil, colorHex: "#12345G")
        }
    }

    @Test func parentRules() async throws {
        let work = try await store.createType(name: "Work", parentID: nil, colorHex: nil)
        let coding = try await store.createType(name: "Coding", parentID: work.id, colorHex: nil)
        await #expect(throws: StoreError.wouldNestMoreThanOneLevel) {
            try await store.createType(name: "Swift", parentID: coding.id, colorHex: nil)
        }
        let missing = UUID()
        await #expect(throws: StoreError.typeNotFound(missing)) {
            try await store.createType(name: "Swift", parentID: missing, colorHex: nil)
        }
        let old = try await store.createType(name: "Old", parentID: nil, colorHex: nil)
        try await store.archiveType(id: old.id, at: t(0))
        await #expect(throws: StoreError.typeIsArchived(old.id)) {
            try await store.createType(name: "Swift", parentID: old.id, colorHex: nil)
        }
        let home = try await store.createType(name: "Home", parentID: nil, colorHex: nil)
        await #expect(throws: StoreError.wouldNestMoreThanOneLevel) { try await store.setTypeParent(id: work.id, parentID: home.id) }
        await #expect(throws: StoreError.wouldNestMoreThanOneLevel) { try await store.setTypeParent(id: home.id, parentID: coding.id) }
        await #expect(throws: StoreError.wouldNestMoreThanOneLevel) { try await store.setTypeParent(id: home.id, parentID: home.id) }
    }

    @Test func renameAndRecolor() async throws {
        let work = try await store.createType(name: "Work", parentID: nil, colorHex: nil)
        let home = try await store.createType(name: "Home", parentID: nil, colorHex: nil)
        try await store.renameType(id: work.id, to: " WORK ")
        await #expect(throws: StoreError.duplicateTypeName("home")) { try await store.renameType(id: work.id, to: "home") }
        await #expect(throws: StoreError.emptyTypeName) { try await store.renameType(id: work.id, to: "") }
        try await store.setTypeColor(id: home.id, colorHex: "#0f8f84")
        let types = try await store.allTypes()
        #expect(types.first { $0.id == work.id }?.name == "WORK")
        #expect(types.first { $0.id == home.id }?.colorHex == "#0F8F84")
    }

    @Test func setParentMovesToTheEndOfTheNewSiblings() async throws {
        let work = try await store.createType(name: "Work", parentID: nil, colorHex: nil)
        _ = try await store.createType(name: "Coding", parentID: work.id, colorHex: nil)
        let reading = try await store.createType(name: "Reading", parentID: nil, colorHex: nil)
        try await store.setTypeParent(id: reading.id, parentID: work.id)
        var moved = try #require(try await store.allTypes().first { $0.id == reading.id })
        #expect(moved.parentID == work.id)
        #expect(moved.sortOrder == 1)
        try await store.setTypeParent(id: reading.id, parentID: nil)
        moved = try #require(try await store.allTypes().first { $0.id == reading.id })
        #expect(moved.parentID == nil)
        #expect(moved.sortOrder == 1)
    }

    @Test func reorderSetsSiblingOrder() async throws {
        let a = try await store.createType(name: "A", parentID: nil, colorHex: nil)
        let b = try await store.createType(name: "B", parentID: nil, colorHex: nil)
        let c = try await store.createType(name: "C", parentID: nil, colorHex: nil)
        let child = try await store.createType(name: "Child", parentID: a.id, colorHex: nil)
        try await store.reorderTypes(parentID: nil, orderedIDs: [c.id, a.id])
        #expect(try await store.allTypes().orderedForDisplay().map(\.name) == ["C", "A", "Child", "B"])
        await #expect(throws: StoreError.typeNotFound(child.id)) {
            try await store.reorderTypes(parentID: nil, orderedIDs: [child.id, b.id])
        }
    }

    @Test func archiveStopsAndArchivesChildrenAndUnarchivingAChildRestoresItsParent() async throws {
        let work = try await store.createType(name: "Work", parentID: nil, colorHex: nil)
        let coding = try await store.createType(name: "Coding", parentID: work.id, colorHex: nil)
        try await store.startTimer(typeID: coding.id, at: t(0), exclusive: false)
        try await store.archiveType(id: work.id, at: t(60))
        #expect(try await store.runningEntries().isEmpty)
        #expect(try await store.allEntries().allSatisfy { $0.end == t(60) })
        let archived = try await store.allTypes()
        #expect(archived.allSatisfy { $0.archivedAt == t(60) })
        await #expect(throws: StoreError.typeIsArchived(coding.id)) {
            try await store.startTimer(typeID: coding.id, at: t(100), exclusive: false)
        }
        try await store.unarchiveType(id: coding.id)
        #expect(try await store.allTypes().allSatisfy { !$0.isArchived })
    }

    @Test func mergeRepointsEntriesAndDeletesSource() async throws {
        let a = try await store.createType(name: "A", parentID: nil, colorHex: nil)
        let b = try await store.createType(name: "B", parentID: nil, colorHex: nil)
        _ = try await store.createEntry(typeID: a.id, start: t(0), end: t(10), comment: "")
        try await store.startTimer(typeID: a.id, at: t(20), exclusive: false)
        try await store.startTimer(typeID: b.id, at: t(30), exclusive: false)
        try await store.mergeType(a.id, into: b.id, at: t(50))
        let entries = try await store.allEntries()
        #expect(entries.count == 3)
        #expect(entries.allSatisfy { $0.typeID == b.id })
        #expect(entries.map(\.end) == [t(10), t(50), nil])
        #expect(try await store.allTypes().map(\.id) == [b.id])
    }

    @Test func mergeMovesARunningEntryWhenTargetIsIdle() async throws {
        let a = try await store.createType(name: "A", parentID: nil, colorHex: nil)
        let b = try await store.createType(name: "B", parentID: nil, colorHex: nil)
        try await store.startTimer(typeID: a.id, at: t(0), exclusive: false)
        try await store.mergeType(a.id, into: b.id, at: t(50))
        #expect(try await store.runningEntries().map(\.typeID) == [b.id])
    }

    @Test func mergeRefusals() async throws {
        let work = try await store.createType(name: "Work", parentID: nil, colorHex: nil)
        let coding = try await store.createType(name: "Coding", parentID: work.id, colorHex: nil)
        await #expect(throws: StoreError.typeHasChildren(work.id)) { try await store.mergeType(work.id, into: coding.id, at: t(0)) }
        await #expect(throws: StoreError.mergeIntoSelf) { try await store.mergeType(work.id, into: work.id, at: t(0)) }
        // A child can be merged into its parent.
        try await store.mergeType(coding.id, into: work.id, at: t(0))
    }

    @Test func deleteOnlyWhenEmptyAndChildless() async throws {
        let work = try await store.createType(name: "Work", parentID: nil, colorHex: nil)
        let coding = try await store.createType(name: "Coding", parentID: work.id, colorHex: nil)
        let entry = try await store.createEntry(typeID: coding.id, start: t(0), end: t(5), comment: "")
        await #expect(throws: StoreError.typeHasChildren(work.id)) { try await store.deleteType(id: work.id) }
        await #expect(throws: StoreError.typeHasEntries(coding.id)) { try await store.deleteType(id: coding.id) }
        try await store.deleteEntry(id: entry.id)
        try await store.deleteType(id: coding.id)
        try await store.deleteType(id: work.id)
        #expect(try await store.allTypes().isEmpty)
    }

    @Test func entryCountsIncludeEveryType() async throws {
        let a = try await store.createType(name: "A", parentID: nil, colorHex: nil)
        let b = try await store.createType(name: "B", parentID: nil, colorHex: nil)
        _ = try await store.createEntry(typeID: a.id, start: t(0), end: t(5), comment: "")
        _ = try await store.createEntry(typeID: a.id, start: t(10), end: t(15), comment: "")
        #expect(try await store.entryCounts() == [a.id: 2, b.id: 0])
    }
}
