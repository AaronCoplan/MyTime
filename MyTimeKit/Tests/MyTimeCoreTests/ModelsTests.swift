import Foundation
import Testing
@testable import MyTimeCore

@Suite struct ModelsTests {
    @Test func displayOrderPutsChildrenAfterTheirParent() {
        let work = ActivityType(name: "Work", colorHex: "#2456C2", sortOrder: 0)
        let home = ActivityType(name: "In House", colorHex: "#0F8F84", sortOrder: 1)
        let coding = ActivityType(name: "Coding @ Work", parentID: work.id, colorHex: "#E8892A", sortOrder: 0)
        let old = ActivityType(name: "Old", colorHex: "#4A5568", sortOrder: 2, archivedAt: Date(timeIntervalSince1970: 0))

        #expect([home, coding, old, work].orderedForDisplay().map(\.name) == ["Work", "Coding @ Work", "In House"])
        #expect([home, coding, old, work].orderedForDisplay(includeArchived: true).map(\.name)
                == ["Work", "Coding @ Work", "In House", "Old"])
    }

    @Test func nextColorPrefersUnusedThenLeastUsed() {
        #expect(TypePalette.nextColor(used: []) == "#2456C2")
        #expect(TypePalette.nextColor(used: ["#2456c2"]) == "#E8892A")
        let all = TypePalette.colors.map(\.hex)
        #expect(TypePalette.nextColor(used: all + ["#2456C2"]) == "#E8892A")
    }

    @Test func runningEntryIntervalEndsAtNow() {
        let start = Date(timeIntervalSince1970: 1_000)
        let entry = Entry(typeID: UUID(), start: start)
        #expect(entry.isRunning)
        #expect(entry.interval(now: start.addingTimeInterval(90)).duration == 90)
        #expect(entry.interval(now: start.addingTimeInterval(-5)).duration == 0)
        #expect(Date(timeIntervalSince1970: 12.9).wholeSeconds == Date(timeIntervalSince1970: 12))
    }
}
