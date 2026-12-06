import Foundation

extension Store {
    /// Entries that share any time with `range` (half-open), oldest first. Running entries extend forever.
    public func entries(overlapping range: DateInterval) throws -> [Entry] {
        try read {
            // Entries are whole seconds, so widening the bounds to whole seconds loses nothing.
            let lower = Date(timeIntervalSince1970: range.start.timeIntervalSince1970.rounded(.down))
            let upper = Date(timeIntervalSince1970: range.end.timeIntervalSince1970.rounded(.up))
            return try db.query("""
                SELECT \(Self.entryColumns) FROM entry
                WHERE start_at < ? AND (end_at IS NULL OR end_at > ?)
                ORDER BY start_at, id
                """, [.date(upper), .date(lower)], Self.entry)
        }
    }

    /// Oldest first.
    public func allEntries() throws -> [Entry] {
        try read { try db.query("SELECT \(Self.entryColumns) FROM entry ORDER BY start_at, id", [], Self.entry) }
    }

    public func entry(id: UUID) throws -> Entry? {
        try read { try fetchEntry(id) }
    }

    /// A running entry (`end == nil`) needs a type that is not archived and not already running.
    public func createEntry(typeID: UUID, start: Date, end: Date?, comment: String) throws -> Entry {
        try write {
            let entry = Entry(typeID: typeID, start: start.wholeSeconds, end: end?.wholeSeconds, comment: comment)
            try validate(entry)
            try insertEntry(entry)
            return entry
        }
    }

    /// Writes type, start, end, comment and approximate as given. If the entry was running and now
    /// has an end, the running children of its type are stopped at that end as `stopTimer` would.
    public func updateEntry(_ entry: Entry) throws {
        try write {
            guard let existing = try fetchEntry(entry.id) else { throw StoreError.entryNotFound(entry.id) }
            var entry = entry
            entry.start = entry.start.wholeSeconds
            entry.end = entry.end?.wholeSeconds
            try validate(entry)
            try db.run("""
                UPDATE entry SET type_id = ?, start_at = ?, end_at = ?, comment = ?, approximate = ? WHERE id = ?
                """, [.uuid(entry.typeID), .date(entry.start), .date(entry.end), .text(entry.comment),
                      .bool(entry.approximate), .uuid(entry.id)])
            if existing.isRunning, let end = entry.end {
                let children = try db.query("""
                    SELECT \(Self.entryColumns) FROM entry
                    WHERE end_at IS NULL AND type_id IN (SELECT id FROM activity_type WHERE parent_id = ?)
                    """, [.uuid(existing.typeID)], Self.entry)
                for child in children { try endEntry(child, at: end) }
            }
        }
    }

    public func deleteEntry(id: UUID) throws {
        try write {
            try db.run("DELETE FROM entry WHERE id = ?", [.uuid(id)])
            if db.changes == 0 { throw StoreError.entryNotFound(id) }
        }
    }

    // MARK: Helpers

    func fetchEntry(_ id: UUID) throws -> Entry? {
        try db.query("SELECT \(Self.entryColumns) FROM entry WHERE id = ?", [.uuid(id)], Self.entry).first
    }

    /// Checks made before writing so the caller gets a specific error; the schema enforces the same.
    private func validate(_ entry: Entry) throws {
        let type = try requireType(entry.typeID)
        if let end = entry.end, end < entry.start { throw StoreError.endBeforeStart }
        if entry.isRunning {
            if type.isArchived { throw StoreError.typeIsArchived(type.id) }
            if let running = try runningEntry(typeID: type.id), running.id != entry.id {
                throw StoreError.typeAlreadyRunning(type.id)
            }
        }
    }
}
