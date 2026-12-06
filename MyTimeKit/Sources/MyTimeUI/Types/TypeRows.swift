import Foundation
import MyTimeCore

/// One row of the Types list.
struct TypeListRow: Identifiable, Equatable, Sendable {
    var id: UUID
    var name: String
    var colorHex: String
    /// Drawn indented under its parent.
    var isChild: Bool
    /// The number key the type has in the panel, 1 to 9; nil after that and for archived types.
    var key: Int?
    var entryCount: Int
    /// All-time rollup: for a parent, the time covered by it or any child, counted once.
    var allTimeSeconds: Int
    var isArchived: Bool
    var canMoveUp: Bool
    var canMoveDown: Bool
}

/// The rules of the Types screen, kept out of the view so they can be tested.
enum TypeRows {
    /// Active types in panel order (which also assigns the number keys), each child under its parent.
    static func active(types: [ActivityType], counts: [UUID: Int], totals: TimeSummary) -> [TypeListRow] {
        let ordered = types.orderedForDisplay()
        let activeIDs = Set(ordered.map(\.id))
        return ordered.enumerated().map { index, type in
            let isChild = type.parentID.map(activeIDs.contains) ?? false
            let siblings = activeSiblings(of: type, in: types)
            let position = siblings.firstIndex(of: type.id) ?? 0
            return TypeListRow(id: type.id, name: type.name, colorHex: type.colorHex, isChild: isChild,
                               key: index < 9 ? index + 1 : nil, entryCount: counts[type.id] ?? 0,
                               allTimeSeconds: totals.rollupSeconds[type.id] ?? 0, isArchived: false,
                               canMoveUp: position > 0, canMoveDown: position < siblings.count - 1)
        }
    }

    static func archived(types: [ActivityType], counts: [UUID: Int], totals: TimeSummary) -> [TypeListRow] {
        types.orderedForDisplay(includeArchived: true).filter(\.isArchived).map { type in
            TypeListRow(id: type.id, name: type.name, colorHex: type.colorHex, isChild: false, key: nil,
                        entryCount: counts[type.id] ?? 0, allTimeSeconds: totals.rollupSeconds[type.id] ?? 0,
                        isArchived: true, canMoveUp: false, canMoveDown: false)
        }
    }

    /// The ids of the active types that share `type`'s parent, in display order.
    static func activeSiblings(of type: ActivityType, in types: [ActivityType]) -> [UUID] {
        types.filter { !$0.isArchived && $0.parentID == type.parentID }
            .sorted { ($0.sortOrder, $0.name.lowercased()) < ($1.sortOrder, $1.name.lowercased()) }
            .map(\.id)
    }

    /// The arguments for `Store.reorderTypes` that move `id` one place up (-1) or down (+1) among
    /// its siblings, or nil when it is already at that end.
    static func reorder(_ id: UUID, by offset: Int, in types: [ActivityType]) -> (parentID: UUID?, orderedIDs: [UUID])? {
        guard let type = types.first(where: { $0.id == id }) else { return nil }
        var siblings = activeSiblings(of: type, in: types)
        guard let index = siblings.firstIndex(of: id), siblings.indices.contains(index + offset) else { return nil }
        siblings.swapAt(index, index + offset)
        return (type.parentID, siblings)
    }

    /// Types `type` could be nested under: top level, not archived, not itself. Empty for a type
    /// that has children, since it cannot become a child.
    static func eligibleParents(for type: ActivityType, in types: [ActivityType]) -> [ActivityType] {
        guard !hasChildren(type.id, in: types) else { return [] }
        return types.orderedForDisplay().filter { $0.parentID == nil && $0.id != type.id }
    }

    static func hasChildren(_ id: UUID, in types: [ActivityType]) -> Bool {
        types.contains { $0.parentID == id }
    }

    static func canDelete(_ type: ActivityType, entryCount: Int, in types: [ActivityType]) -> Bool {
        entryCount == 0 && !hasChildren(type.id, in: types)
    }

    /// Every other active type, in display order. Archived types are left out: a running entry
    /// merged into one would keep running on a type no screen lists.
    static func mergeTargets(for type: ActivityType, in types: [ActivityType]) -> [ActivityType] {
        types.orderedForDisplay().filter { $0.id != type.id }
    }

    /// "New type", or "New type 2" and so on when that name is taken (ignoring case, as the store does).
    static func newTypeName(existing types: [ActivityType]) -> String {
        let taken = Set(types.map { $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })
        var number = 1
        while true {
            let name = number == 1 ? "New type" : "New type \(number)"
            if !taken.contains(name.lowercased()) { return name }
            number += 1
        }
    }

    struct MergeConfirmation: Equatable {
        var title: String
        var message: String
    }

    static func mergeConfirmation(source: String, target: String, entries: Int) -> MergeConfirmation {
        let moved = switch entries {
        case 0: "“\(source)” has no entries."
        case 1: "1 entry will move to “\(target)”."
        default: "\(count(entries)) entries will move to “\(target)”."
        }
        return MergeConfirmation(title: "Merge “\(source)” into “\(target)”?",
                                 message: "\(moved) “\(source)” will be deleted.")
    }

    /// "1,204".
    static func count(_ value: Int) -> String {
        value.formatted(.number.grouping(.automatic).locale(Locale(identifier: "en_US")))
    }
}
