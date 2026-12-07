import Foundation
import MyTimeCore
import Testing
@testable import MyTimeUI

@Suite struct TypeRowsTests {
    let work = ActivityType(name: "Work", colorHex: "#2456C2", sortOrder: 0)
    let inHouse = ActivityType(name: "In House", colorHex: "#0F8F84", sortOrder: 1)
    let old = ActivityType(name: "Old", colorHex: "#4A5568", sortOrder: 2, archivedAt: Date(timeIntervalSince1970: 0))
    let codingID = UUID()
    let meetingsID = UUID()
    var coding: ActivityType { ActivityType(id: codingID, name: "Coding @ Work", parentID: work.id, colorHex: "#E8892A", sortOrder: 0) }
    var meetings: ActivityType { ActivityType(id: meetingsID, name: "Meetings", parentID: work.id, colorHex: "#7A4FC4", sortOrder: 1) }
    var types: [ActivityType] { [inHouse, meetings, old, work, coding] }

    var totals: TimeSummary {
        TimeSummary(trackedSeconds: 10_000, ownSeconds: [:],
                    rollupSeconds: [work.id: 9000, codingID: 4000, inHouse.id: 1000, old.id: 500])
    }

    @Test func activeRowsFollowPanelOrderWithChildrenUnderParents() {
        let rows = TypeRows.active(types: types, counts: [work.id: 1204, codingID: 12], totals: totals)
        #expect(rows.map(\.name) == ["Work", "Coding @ Work", "Meetings", "In House"])
        #expect(rows.map(\.isChild) == [false, true, true, false])
        #expect(rows.map(\.key) == [1, 2, 3, 4])
        #expect(rows.map(\.entryCount) == [1204, 12, 0, 0])
        // A parent shows its rollup.
        #expect(rows.map(\.allTimeSeconds) == [9000, 4000, 0, 1000])
        #expect(!rows.contains { $0.isArchived })
    }

    @Test func keysStopAfterNine() {
        let many = (0..<11).map { ActivityType(name: "T\($0)", colorHex: "#2456C2", sortOrder: $0) }
        let keys = TypeRows.active(types: many, counts: [:], totals: TimeSummary()).map(\.key)
        #expect(keys == [1, 2, 3, 4, 5, 6, 7, 8, 9, nil, nil])
    }

    @Test func moveButtonsWorkAmongSiblings() {
        let rows = TypeRows.active(types: types, counts: [:], totals: totals)
        let byName = Dictionary(uniqueKeysWithValues: rows.map { ($0.name, $0) })
        #expect(byName["Work"]?.canMoveUp == false)
        #expect(byName["Work"]?.canMoveDown == true)
        #expect(byName["In House"]?.canMoveUp == true)
        // The archived sibling does not count as somewhere to move to.
        #expect(byName["In House"]?.canMoveDown == false)
        #expect(byName["Coding @ Work"]?.canMoveUp == false)
        #expect(byName["Meetings"]?.canMoveDown == false)
    }

    @Test func archivedRowsAreListedSeparately() {
        let rows = TypeRows.archived(types: types, counts: [old.id: 3], totals: totals)
        #expect(rows.map(\.name) == ["Old"])
        #expect(rows.first?.isArchived == true)
        #expect(rows.first?.key == nil)
        #expect(rows.first?.entryCount == 3)
        #expect(TypeRows.archived(types: [work], counts: [:], totals: totals).isEmpty)
    }

    @Test func reorderSwapsWithTheNeighbour() throws {
        let down = try #require(TypeRows.reorder(work.id, by: 1, in: types))
        #expect(down.parentID == nil)
        #expect(down.orderedIDs == [inHouse.id, work.id])
        let up = try #require(TypeRows.reorder(meetingsID, by: -1, in: types))
        #expect(up.parentID == work.id)
        #expect(up.orderedIDs == [meetingsID, codingID])
        #expect(TypeRows.reorder(work.id, by: -1, in: types) == nil)
        #expect(TypeRows.reorder(UUID(), by: 1, in: types) == nil)
    }

    @Test func eligibleParentsAreActiveTopLevelTypesOtherThanItself() {
        #expect(TypeRows.eligibleParents(for: inHouse, in: types).map(\.name) == ["Work"])
        #expect(TypeRows.eligibleParents(for: coding, in: types).map(\.name) == ["Work", "In House"])
        // A type with children cannot become a child.
        #expect(TypeRows.eligibleParents(for: work, in: types).isEmpty)
        #expect(TypeRows.eligibleParents(for: old, in: types).map(\.name) == ["Work", "In House"])
    }

    @Test func onlyAnEmptyChildlessTypeCanBeDeleted() {
        #expect(TypeRows.canDelete(inHouse, entryCount: 0, in: types))
        #expect(!TypeRows.canDelete(inHouse, entryCount: 1, in: types))
        #expect(!TypeRows.canDelete(work, entryCount: 0, in: types))
    }

    @Test func mergeTargetsAreEveryOtherActiveType() {
        #expect(TypeRows.mergeTargets(for: coding, in: types).map(\.name) == ["Work", "Meetings", "In House"])
        #expect(TypeRows.mergeTargets(for: old, in: types).map(\.name) == ["Work", "Coding @ Work", "Meetings", "In House"])
    }

    @Test func newTypeNamesAvoidTakenNames() {
        #expect(TypeRows.newTypeName(existing: types) == "New type")
        let taken = types + [ActivityType(name: "new type", colorHex: "#2456C2"),
                             ActivityType(name: "New type 2", colorHex: "#2456C2")]
        #expect(TypeRows.newTypeName(existing: taken) == "New type 3")
    }

    @Test func mergeConfirmationNamesBothTypesAndTheEntriesThatMove() {
        let many = TypeRows.mergeConfirmation(source: "Coding @ Work", target: "Work", entries: 2718)
        #expect(many.title == "Merge “Coding @ Work” into “Work”?")
        #expect(many.message == "2,718 entries will move to “Work”. “Coding @ Work” will be deleted.")
        #expect(TypeRows.mergeConfirmation(source: "A", target: "B", entries: 1).message
            == "1 entry will move to “B”. “A” will be deleted.")
        #expect(TypeRows.mergeConfirmation(source: "A", target: "B", entries: 0).message
            == "“A” has no entries. “A” will be deleted.")
    }
}

@Suite struct TypesErrorMessageTests {
    @Test func storeErrorsReadAsSentences() {
        #expect(AppAlert(error: StoreError.duplicateTypeName("Work")).message == "There is already a type called “Work”.")
        #expect(AppAlert(error: StoreError.emptyTypeName).message == "A type needs a name.")
        #expect(AppAlert(error: StoreError.typeHasEntries(UUID())).message.hasPrefix("This type has entries"))
        #expect(AppAlert(error: StoreError.csvRow(line: 4, .endBeforeStart)).message == "Line 4: The end is before the start.")
        #expect(!AppAlert(error: StoreError.mergeIntoSelf).message.contains("mergeIntoSelf"))
    }

    /// Renaming to a name another type has (in any case) is refused by the store, which is what
    /// makes the name field show the error and revert.
    @Test func duplicateAndEmptyNamesAreRefused() async throws {
        let store = try Store(location: .inMemory)
        let work = try await store.createType(name: "Work", parentID: nil, colorHex: nil)
        let other = try await store.createType(name: "Other", parentID: nil, colorHex: nil)
        await #expect(throws: StoreError.duplicateTypeName("work")) {
            try await store.renameType(id: other.id, to: "work")
        }
        await #expect(throws: StoreError.emptyTypeName) {
            try await store.renameType(id: other.id, to: "  ")
        }
        try await store.renameType(id: work.id, to: "Work")
    }
}
