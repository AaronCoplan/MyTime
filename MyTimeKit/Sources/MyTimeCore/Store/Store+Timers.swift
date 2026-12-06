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
