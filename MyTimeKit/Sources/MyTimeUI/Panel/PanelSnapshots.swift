import MyTimeCore
import SwiftUI

extension SnapshotCatalog {
    static var panel: [SnapshotScreen] {
        [
            SnapshotScreen("panel-running") { $0.wrap(PanelView()) },
            SnapshotScreen("panel-idle", prepare: { context in
                try await context.store.stopAllTimers(at: context.model.now())
            }) { $0.wrap(PanelView()) },
            SnapshotScreen("panel-empty", prepare: removeEverything) { $0.wrap(PanelView()) },
            SnapshotScreen("panel-many", prepare: addManyTypes) { $0.wrap(PanelView()) },
        ]
    }

    /// No types at all, as on first launch.
    private static func removeEverything(_ context: SnapshotContext) async throws {
        let store = context.store
        // Stop first: deleting a running parent's entry while its child still runs starts the
        // parent again, and then its type could not be deleted.
        try await store.stopAllTimers(at: context.model.now())
        for entry in try await store.allEntries() {
            try await store.deleteEntry(id: entry.id)
        }
        // Children first: a type with children cannot be deleted.
        let types = try await store.allTypes().sorted { ($0.parentID != nil) && ($1.parentID == nil) }
        for type in types {
            try await store.deleteType(id: type.id)
        }
    }

    /// Twelve types, some nested, with Work, Coding and Piano running, so the list has to scroll.
    private static func addManyTypes(_ context: SnapshotContext) async throws {
        let store = context.store
        let now = context.model.now()
        let types = try await store.allTypes()
        guard let work = types.first(where: { $0.name == "Work" }),
              let inHouse = types.first(where: { $0.name == "In House" }) else { throw SampleTypesMissing() }

        let email = try await store.createType(name: "Email", parentID: work.id, colorHex: nil)
        _ = try await store.createType(name: "Meetings", parentID: work.id, colorHex: nil)
        _ = try await store.createType(name: "Cooking", parentID: inHouse.id, colorHex: nil)
        let reading = try await store.createType(name: "Reading", parentID: nil, colorHex: nil)
        _ = try await store.createType(name: "Exercise", parentID: nil, colorHex: nil)
        let side = try await store.createType(name: "Side project", parentID: nil, colorHex: nil)
        _ = try await store.createType(name: "Design @ Side project", parentID: side.id, colorHex: nil)
        _ = try await store.createType(name: "Errands", parentID: nil, colorHex: nil)
        let piano = try await store.createType(name: "Piano", parentID: nil, colorHex: nil)

        let hour: Double = 3600
        _ = try await store.createEntry(typeID: reading.id, start: now.addingTimeInterval(-7.5 * hour),
                                        end: now.addingTimeInterval(-6.8 * hour), comment: "")
        _ = try await store.createEntry(typeID: email.id, start: now.addingTimeInterval(-5 * hour),
                                        end: now.addingTimeInterval(-4.6 * hour), comment: "")
        try await store.startTimer(typeID: piano.id, at: now.addingTimeInterval(-(18 * 60 + 5)), exclusive: false)
    }

    /// The sample data no longer has the types this screenshot builds on.
    private struct SampleTypesMissing: Error {}
}
