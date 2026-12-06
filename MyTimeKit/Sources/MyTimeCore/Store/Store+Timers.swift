import Foundation

extension Store {
    public func runningEntries() throws -> [Entry] {
        try read { try fetchRunningEntries() }
    }

    /// Starts the type, and its parent if the parent is not running. With `exclusive`, every other
    /// running entry except the parent's is stopped first. Starting a running type changes nothing.
    public func startTimer(typeID: UUID, at: Date, exclusive: Bool) throws {
        try write { try start(typeID, at: at.wholeSeconds, exclusive: exclusive) }
    }

    /// Stops the type and its running children at the same instant. Not running: nothing happens.
    public func stopTimer(typeID: UUID, at: Date) throws {
        try write {
            _ = try requireType(typeID)
            try stopType(typeID, at: at.wholeSeconds)
        }
    }

    /// Running: stops it, unless `exclusive`, in which case it keeps running and everything else
    /// except its parent stops. Not running: starts it.
    public func toggleTimer(typeID: UUID, at: Date, exclusive: Bool) throws {
        try write {
            let at = at.wholeSeconds
            if try runningEntry(typeID: typeID) != nil, !exclusive {
                try stopType(typeID, at: at)
            } else {
                try start(typeID, at: at, exclusive: exclusive)
            }
        }
    }

    public func stopAllTimers(at: Date) throws {
        try write {
            let at = at.wholeSeconds
            for entry in try fetchRunningEntries() { try endEntry(entry, at: at) }
        }
    }

    // MARK: Helpers (inside a transaction)

    func fetchRunningEntries() throws -> [Entry] {
        try db.query("SELECT \(Self.entryColumns) FROM entry WHERE end_at IS NULL ORDER BY start_at, id", [], Self.entry)
    }

    func runningEntry(typeID: UUID) throws -> Entry? {
        try db.query("SELECT \(Self.entryColumns) FROM entry WHERE end_at IS NULL AND type_id = ?",
                     [.uuid(typeID)], Self.entry).first
    }

    private func start(_ typeID: UUID, at: Date, exclusive: Bool) throws {
        let type = try requireType(typeID)
        if type.isArchived { throw StoreError.typeIsArchived(typeID) }
        let parent = try type.parentID.map(requireType)
        if let parent, parent.isArchived { throw StoreError.typeIsArchived(parent.id) }

        if exclusive {
            var keep: Set<UUID> = [typeID]
            if let parent { keep.insert(parent.id) }
            for entry in try fetchRunningEntries() where !keep.contains(entry.typeID) {
                try endEntry(entry, at: at)
            }
        }
        if let parent, try runningEntry(typeID: parent.id) == nil {
            try insertEntry(Entry(typeID: parent.id, start: at))
        }
        if try runningEntry(typeID: typeID) == nil {
            try insertEntry(Entry(typeID: typeID, start: at))
        }
    }

    /// Ends the type's running entry and those of its children.
    func stopType(_ typeID: UUID, at: Date) throws {
        let running = try db.query("""
            SELECT \(Self.entryColumns) FROM entry
            WHERE end_at IS NULL AND type_id IN (SELECT id FROM activity_type WHERE id = ?1 OR parent_id = ?1)
            """, [.uuid(typeID)], Self.entry)
        for entry in running { try endEntry(entry, at: at) }
    }

    /// The closing check for any write that can change which entries run outside the timer
    /// paths (entry edits, re-parenting, merges, imports). Restores "a running child implies a
    /// running parent" the way `startTimer` would have: an idle parent starts at the earliest start
    /// among its running children. Then refuses the write if an archived type would be running,
    /// including a parent that would have to be started.
    func enforceTimerRules() throws {
        for (parentID, start) in try Self.idleParentsOfRunningChildren(db) {
            let parent = try requireType(parentID)
            if parent.isArchived { throw StoreError.typeIsArchived(parentID) }
            try insertEntry(Entry(typeID: parentID, start: start))
        }
        if let archived = try Self.archivedRunningTypes(db, limit: 1).first {
            throw StoreError.typeIsArchived(archived)
        }
    }

    /// Run when a database is opened. Brings a state that no current write can produce, but that
    /// older versions could leave behind, back within the timer rules, so it cannot make every
    /// later write fail the closing check. A running child whose parent is idle starts the parent
    /// at the earliest running child's start, as `enforceTimerRules` does; then any archived type
    /// with a running entry is unarchived, since ending the entry would mean inventing an end
    /// time. One transaction; writes nothing at all when the state is already sound.
    static func repairTimerRules(_ db: SQLiteConnection) throws {
        guard try !idleParentsOfRunningChildren(db).isEmpty || !archivedRunningTypes(db, limit: 1).isEmpty else {
            return
        }
        _ = try db.immediateTransaction {
            for (parentID, start) in try idleParentsOfRunningChildren(db) {
                let entry = Entry(typeID: parentID, start: start)
                try db.run("INSERT INTO entry (id, type_id, start_at) VALUES (?, ?, ?)",
                           [.uuid(entry.id), .uuid(entry.typeID), .date(entry.start)])
            }
            // A parent started above is unarchived with its child, so no child stays under an
            // archived parent.
            for typeID in try archivedRunningTypes(db, limit: nil) {
                try db.run("UPDATE activity_type SET archived_at = NULL WHERE id = ?", [.uuid(typeID)])
            }
        }
    }

    /// Each parent type with no running entry that has a running child, with the earliest start
    /// among its running children.
    static func idleParentsOfRunningChildren(_ db: SQLiteConnection) throws -> [(UUID, Date)] {
        try db.query("""
            SELECT c.parent_id, min(e.start_at) FROM entry e JOIN activity_type c ON c.id = e.type_id
            WHERE e.end_at IS NULL AND c.parent_id IS NOT NULL
              AND NOT EXISTS (SELECT 1 FROM entry p WHERE p.type_id = c.parent_id AND p.end_at IS NULL)
            GROUP BY c.parent_id
            """) { (try uuid($0, 0), date($0, 1)) }
    }

    /// Archived types that have a running entry.
    static func archivedRunningTypes(_ db: SQLiteConnection, limit: Int?) throws -> [UUID] {
        try db.query("""
            SELECT DISTINCT t.id FROM entry e JOIN activity_type t ON t.id = e.type_id
            WHERE e.end_at IS NULL AND t.archived_at IS NOT NULL LIMIT ?
            """, [.int(limit ?? -1)]) { try uuid($0, 0) }
    }

    /// Ends a running entry no earlier than its start; one that would last zero seconds is deleted.
    func endEntry(_ entry: Entry, at: Date) throws {
        let end = max(at.wholeSeconds, entry.start)
        if end == entry.start {
            try db.run("DELETE FROM entry WHERE id = ?", [.uuid(entry.id)])
        } else {
            try db.run("UPDATE entry SET end_at = ? WHERE id = ?", [.date(end), .uuid(entry.id)])
        }
    }

    func insertEntry(_ entry: Entry) throws {
        try db.run("""
            INSERT INTO entry (id, type_id, start_at, end_at, comment, approximate, import_batch_id)
            VALUES (?, ?, ?, ?, ?, ?, ?)
            """, [.uuid(entry.id), .uuid(entry.typeID), .date(entry.start), .date(entry.end), .text(entry.comment),
                  .bool(entry.approximate), .uuid(entry.importBatchID)])
    }
}
