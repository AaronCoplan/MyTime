import Foundation

extension Store {
    /// Every type, archived included, in no particular order. Callers sort with `orderedForDisplay`.
    public func allTypes() throws -> [ActivityType] {
        try read { try fetchAllTypes() }
    }

    /// `colorHex: nil` picks the next palette color. The new type goes last among its siblings.
    public func createType(name: String, parentID: UUID?, colorHex: String?) throws -> ActivityType {
        try write {
            let name = try validatedName(name, renaming: nil)
            if let parentID { try validateParent(parentID, forChild: nil) }
            let color = try colorHex.map(Self.normalizedColor)
            return try insertType(name: name, parentID: parentID, colorHex: color, batchID: nil)
        }
    }

    public func renameType(id: UUID, to name: String) throws {
        try write {
            _ = try requireType(id)
            let name = try validatedName(name, renaming: id)
            try db.run("UPDATE activity_type SET name = ? WHERE id = ?", [.text(name), .uuid(id)])
        }
    }

    public func setTypeColor(id: UUID, colorHex: String) throws {
        try write {
            _ = try requireType(id)
            let color = try Self.normalizedColor(colorHex)
            try db.run("UPDATE activity_type SET color = ? WHERE id = ?", [.text(color), .uuid(id)])
        }
    }

    /// Moves a type under `parentID`, or to the top level when nil. It goes last among its new siblings.
    public func setTypeParent(id: UUID, parentID: UUID?) throws {
        try write {
            let type = try requireType(id)
            guard type.parentID != parentID else { return }
            if let parentID { try validateParent(parentID, forChild: id) }
            let order = try nextSortOrder(parentID: parentID)
            try db.run("UPDATE activity_type SET parent_id = ?, sort_order = ? WHERE id = ?",
                       [.uuid(parentID), .int(order), .uuid(id)])
            // A running type moved under an idle parent starts the parent.
            try enforceTimerRules()
        }
    }

    /// Sets the order of the children of `parentID` (or of the top-level types when nil).
    /// Siblings missing from `orderedIDs` keep their relative order after the listed ones.
    /// An id that is not one of those siblings is reported as `typeNotFound`.
    public func reorderTypes(parentID: UUID?, orderedIDs: [UUID]) throws {
        try write {
            let siblings = try fetchAllTypes()
                .filter { $0.parentID == parentID }
                .sorted { ($0.sortOrder, $0.name.lowercased()) < ($1.sortOrder, $1.name.lowercased()) }
            let siblingIDs = Set(siblings.map(\.id))
            var seen = Set<UUID>()
            var order: [UUID] = []
            for id in orderedIDs where seen.insert(id).inserted {
                guard siblingIDs.contains(id) else { throw StoreError.typeNotFound(id) }
                order.append(id)
            }
            order += siblings.map(\.id).filter { !seen.contains($0) }
            let current = Dictionary(uniqueKeysWithValues: siblings.map { ($0.id, $0.sortOrder) })
            try db.withStatement("UPDATE activity_type SET sort_order = ? WHERE id = ?") { update in
                for (index, id) in order.enumerated() where current[id] != index {
                    try update.run([.int(index), .uuid(id)])
                }
            }
        }
    }

    /// Stops the type (and so its children), then archives it and its children.
    public func archiveType(id: UUID, at: Date) throws {
        try write {
            _ = try requireType(id)
            try stopType(id, at: at.wholeSeconds)
            try db.run("""
                UPDATE activity_type SET archived_at = ?1
                WHERE (id = ?2 OR parent_id = ?2) AND archived_at IS NULL
                """, [.date(at), .uuid(id)])
        }
    }

    /// Unarchiving a child also unarchives its parent.
    public func unarchiveType(id: UUID) throws {
        try write {
            let type = try requireType(id)
            try db.run("UPDATE activity_type SET archived_at = NULL WHERE id IN (?, ?) AND archived_at IS NOT NULL",
                       [.uuid(id), .uuid(type.parentID ?? id)])
        }
    }

    /// Moves every entry of `source` to `target` and deletes `source`. Refused with
    /// `typeIsArchived` when that would leave a running entry on an archived target.
    public func mergeType(_ source: UUID, into target: UUID, at: Date) throws {
        try write {
            guard source != target else { throw StoreError.mergeIntoSelf }
            _ = try requireType(source)
            _ = try requireType(target)
            if try hasChildren(source) { throw StoreError.typeHasChildren(source) }
            if let running = try runningEntry(typeID: source), try runningEntry(typeID: target) != nil {
                try endEntry(running, at: at.wholeSeconds)
            }
            try db.run("UPDATE entry SET type_id = ? WHERE type_id = ?", [.uuid(target), .uuid(source)])
            try db.run("DELETE FROM activity_type WHERE id = ?", [.uuid(source)])
            // A running entry moved onto an archived target is refused; onto a child whose parent
            // is idle, it starts the parent.
            try enforceTimerRules()
        }
    }

    /// Only a type with no entries and no children can be deleted.
    public func deleteType(id: UUID) throws {
        try write {
            _ = try requireType(id)
            if try hasChildren(id) { throw StoreError.typeHasChildren(id) }
            if try (db.scalarInt("SELECT count(*) FROM entry WHERE type_id = ?", [.uuid(id)]) ?? 0) > 0 {
                throw StoreError.typeHasEntries(id)
            }
            try db.run("DELETE FROM activity_type WHERE id = ?", [.uuid(id)])
        }
    }

    /// Number of entries per type, with every type present (zero when it has none).
    public func entryCounts() throws -> [UUID: Int] {
        try read {
            let rows = try db.query("""
                SELECT t.id, count(e.id) FROM activity_type t LEFT JOIN entry e ON e.type_id = t.id GROUP BY t.id
                """) { (try Self.uuid($0, 0), $0.int(1)) }
            return Dictionary(uniqueKeysWithValues: rows)
        }
    }

    // MARK: Helpers (call inside a transaction for writes)

    func fetchAllTypes() throws -> [ActivityType] {
        try db.query("SELECT \(Self.typeColumns) FROM activity_type", [], Self.activityType)
    }

    func fetchType(_ id: UUID) throws -> ActivityType? {
        try db.query("SELECT \(Self.typeColumns) FROM activity_type WHERE id = ?", [.uuid(id)], Self.activityType).first
    }

    func requireType(_ id: UUID) throws -> ActivityType {
        guard let type = try fetchType(id) else { throw StoreError.typeNotFound(id) }
        return type
    }

    func hasChildren(_ id: UUID) throws -> Bool {
        try db.scalarInt("SELECT EXISTS (SELECT 1 FROM activity_type WHERE parent_id = ?)", [.uuid(id)]) == 1
    }

    /// Case-insensitive name key. Unicode-aware, unlike SQLite's ASCII-only NOCASE.
    static func nameKey(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// The trimmed name, if it is non-empty and no other type (other than `renaming`) has it.
    func validatedName(_ name: String, renaming: UUID?) throws -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw StoreError.emptyTypeName }
        let key = Self.nameKey(trimmed)
        if try fetchAllTypes().contains(where: { $0.id != renaming && Self.nameKey($0.name) == key }) {
            throw StoreError.duplicateTypeName(trimmed)
        }
        return trimmed
    }

    /// A parent must exist, be top level and not be archived, and a type with children cannot get one.
    func validateParent(_ parentID: UUID, forChild childID: UUID?) throws {
        let parent = try requireType(parentID)
        if parent.parentID != nil || parentID == childID { throw StoreError.wouldNestMoreThanOneLevel }
        if parent.isArchived { throw StoreError.typeIsArchived(parentID) }
        if let childID, try hasChildren(childID) { throw StoreError.wouldNestMoreThanOneLevel }
    }

    static func normalizedColor(_ hex: String) throws -> String {
        let upper = hex.trimmingCharacters(in: .whitespaces).uppercased()
        let digits = upper.utf8.dropFirst()
        guard upper.utf8.first == UInt8(ascii: "#"), digits.count == 6,
              digits.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) }) else {
            throw StoreError.invalidColor(hex)
        }
        return upper
    }

    func nextSortOrder(parentID: UUID?) throws -> Int {
        try db.scalarInt("SELECT coalesce(max(sort_order) + 1, 0) FROM activity_type WHERE parent_id IS ?",
                         [.uuid(parentID)]) ?? 0
    }

    /// Inserts without validating; callers check the name and parent first.
    func insertType(name: String, parentID: UUID?, colorHex: String?, batchID: UUID?) throws -> ActivityType {
        let color: String
        if let colorHex {
            color = colorHex
        } else {
            color = TypePalette.nextColor(used: try db.query("SELECT color FROM activity_type") { $0.text(0) })
        }
        let type = ActivityType(name: name, parentID: parentID, colorHex: color,
                                sortOrder: try nextSortOrder(parentID: parentID))
        try db.run("""
            INSERT INTO activity_type (id, name, parent_id, color, sort_order, archived_at, created_by_batch_id)
            VALUES (?, ?, ?, ?, ?, NULL, ?)
            """, [.uuid(type.id), .text(type.name), .uuid(parentID), .text(color), .int(type.sortOrder), .uuid(batchID)])
        return type
    }
}
