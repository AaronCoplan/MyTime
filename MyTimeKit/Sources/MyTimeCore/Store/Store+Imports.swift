import Foundation

extension Store {
    /// Oldest first.
    public func importBatches() throws -> [ImportBatch] {
        try read {
            try db.query("SELECT \(Self.batchColumns) FROM import_batch ORDER BY imported_at, id", [], Self.importBatch)
        }
    }

    /// Adds every entry of an aTimeLogger export as one undoable batch, in one transaction. The
    /// entries are marked approximate unless the file gave their clock times.
    ///
    /// Type names reuse existing types, ignoring case, and otherwise create types owned by the
    /// batch. `parents` maps a child type name to its parent's name and applies only to types this
    /// import creates; a parent named there that does not exist yet is created too.
    ///
    /// An import with no entries is refused, so a file with every type left out is not recorded
    /// as imported. To import only some of a file's types, pass `ATimeLoggerImport.excluding`.
    public func applyATimeLoggerImport(_ imp: ATimeLoggerImport, parents: [String: String], at: Date) throws -> ImportBatch {
        guard !imp.entries.isEmpty else { throw StoreError.importHasNoEntries }
        return try write {
            if let existing = try db.query("SELECT \(Self.batchColumns) FROM import_batch WHERE file_sha256 = ?",
                                           [.text(imp.fileSHA256)], Self.importBatch).first {
                throw StoreError.fileAlreadyImported(existing)
            }
            let batch = ImportBatch(source: "atimelogger", fileName: imp.fileName, fileSHA256: imp.fileSHA256,
                                    importedAt: at.wholeSeconds, entryCount: imp.entries.count)
            try db.run("INSERT INTO import_batch (\(Self.batchColumns)) VALUES (?, ?, ?, ?, ?, ?)",
                       [.uuid(batch.id), .text(batch.source), .text(batch.fileName), .text(batch.fileSHA256),
                        .date(batch.importedAt), .int(batch.entryCount)])

            let typeIDs = try resolveImportTypes(names: imp.types.map(\.name) + imp.entries.map(\.typeName),
                                                 parents: parents, batchID: batch.id)

            try db.withStatement("""
                INSERT INTO entry (id, type_id, start_at, end_at, comment, approximate, import_batch_id)
                VALUES (?, ?, ?, ?, ?, ?, ?)
                """) { insert in
                for placed in imp.entries {
                    guard let typeID = typeIDs[Self.nameKey(placed.typeName)] else {
                        // resolveImportTypes saw every entry's name, so this cannot happen.
                        preconditionFailure("unresolved type \(placed.typeName)")
                    }
                    try insert.run([.uuid(UUID()), .uuid(typeID), .date(placed.start), .date(placed.end),
                                    .text(placed.comment), .bool(!imp.hasClockTimes), .uuid(batch.id)])
                }
            }
            return batch
        }
    }

    /// Deletes the batch's entries, then the types it created that are now empty and childless,
    /// then the batch itself.
    public func undoImport(batchID: UUID) throws {
        try write {
            guard try db.scalarInt("SELECT count(*) FROM import_batch WHERE id = ?", [.uuid(batchID)]) == 1 else {
                throw StoreError.importBatchNotFound(batchID)
            }
            try db.run("DELETE FROM entry WHERE import_batch_id = ?", [.uuid(batchID)])
            // Children first, so a parent the batch created can go in the second pass.
            for level in ["parent_id IS NOT NULL", "parent_id IS NULL"] {
                try db.run("""
                    DELETE FROM activity_type AS t
                    WHERE t.created_by_batch_id = ? AND t.\(level)
                      AND NOT EXISTS (SELECT 1 FROM entry e WHERE e.type_id = t.id)
                      AND NOT EXISTS (SELECT 1 FROM activity_type c WHERE c.parent_id = t.id)
                    """, [.uuid(batchID)])
            }
            try db.run("DELETE FROM import_batch WHERE id = ?", [.uuid(batchID)])
            // An imported entry edited into a running parent entry may have just been deleted.
            try enforceTimerRules()
        }
    }

    /// What `applyCSVImport` would do, computed by running it and rolling back.
    public func previewCSVImport(_ rows: [CSVEntryRow]) throws -> CSVImportOutcome {
        try dryRun { try applyCSVRows(rows) }
    }

    /// Applies MyTime CSV rows in one transaction. Never deletes. Any failure rolls back
    /// everything and is reported as `StoreError.csvRow` with the row's line.
    ///
    /// Never starts or restarts a timer. A row with no end (an entry that was running when the
    /// file was written) leaves the stored end of an existing entry exactly as it is; for a new
    /// entry it ends at start plus the row's `durationSeconds`. A row that ends an entry still
    /// running here is applied as `updateEntry` would apply it, except that the linked-timer rule
    /// is checked once after the last row: a parent is restarted only for a child the file leaves
    /// running. A row with no end that names another type than an entry still running here is
    /// refused with `cannotMoveRunningEntry`.
    public func applyCSVImport(_ rows: [CSVEntryRow]) throws -> CSVImportOutcome {
        try write { try applyCSVRows(rows) }
    }

    // MARK: Helpers

    /// Maps each name key to a type id, creating missing types owned by `batchID`.
    private func resolveImportTypes(names: [String], parents: [String: String], batchID: UUID) throws -> [String: UUID] {
        var known: [String: ActivityType] = [:]
        for type in try fetchAllTypes() { known[Self.nameKey(type.name)] = type }

        var newNames: [String] = []
        var seen = Set(known.keys)
        for name in names {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { throw StoreError.emptyTypeName }
            if seen.insert(Self.nameKey(trimmed)).inserted { newNames.append(trimmed) }
        }

        var parentByKey: [String: String] = [:]
        for (child, parent) in parents {
            let parent = parent.trimmingCharacters(in: .whitespacesAndNewlines)
            if !parent.isEmpty { parentByKey[Self.nameKey(child)] = parent }
        }

        // A parent named in `parents` but absent from the file and the store is created as well.
        let newKeys = Set(newNames.map(Self.nameKey))
        var extraParents: [String] = []
        for name in newNames {
            if let parent = parentByKey[Self.nameKey(name)], !seen.contains(Self.nameKey(parent)) {
                seen.insert(Self.nameKey(parent))
                extraParents.append(parent)
            }
        }
        let creating = extraParents + newNames
        let creatingKeys = newKeys.union(extraParents.map(Self.nameKey))

        // Colors go by the order the types were listed in (the file lists the most used first),
        // not by the order the rows have to be inserted in, so the main types get the first colors.
        // Parents named only in `parents` are not in the file and come after its types.
        var usedColors = known.values.map(\.colorHex)
        var colorByKey: [String: String] = [:]
        for name in newNames + extraParents {
            let color = TypePalette.nextColor(used: usedColors)
            usedColors.append(color)
            colorByKey[Self.nameKey(name)] = color
        }

        // Parents before children, so the schema's checks see the parent row.
        let topLevel = creating.filter { parentByKey[Self.nameKey($0)] == nil }
        let children = creating.filter { parentByKey[Self.nameKey($0)] != nil }
        for name in topLevel {
            let key = Self.nameKey(name)
            known[key] = try insertType(name: name, parentID: nil, colorHex: colorByKey[key], batchID: batchID)
        }
        for name in children {
            let key = Self.nameKey(name)
            let parentKey = Self.nameKey(parentByKey[key]!)
            guard parentKey != key, let parent = known[parentKey], parent.parentID == nil,
                  !(creatingKeys.contains(parentKey) && parentByKey[parentKey] != nil) else {
                throw StoreError.wouldNestMoreThanOneLevel
            }
            if parent.isArchived { throw StoreError.typeIsArchived(parent.id) }
            known[key] = try insertType(name: name, parentID: parent.id, colorHex: colorByKey[key], batchID: batchID)
        }
        return known.mapValues(\.id)
    }

    /// Shared by preview and apply; must run inside a transaction.
    private func applyCSVRows(_ rows: [CSVEntryRow]) throws -> CSVImportOutcome {
        var outcome = CSVImportOutcome()
        var known: [String: ActivityType] = [:]
        for type in try fetchAllTypes() { known[Self.nameKey(type.name)] = type }

        let select = try db.prepare("SELECT \(Self.entryColumns) FROM entry WHERE id = ?")
        let insert = try db.prepare("""
            INSERT INTO entry (id, type_id, start_at, end_at, comment, approximate) VALUES (?, ?, ?, ?, ?, ?)
            """)
        defer {
            select.finalize()
            insert.finalize()
        }

        for row in rows {
            do {
                let type = try csvType(for: row, known: &known, newTypeNames: &outcome.newTypeNames)
                let start = row.start.wholeSeconds
                let existing = try row.id.flatMap { try select.query([.uuid($0)], Self.entry).first }

                // An empty end says the entry was running when the file was written, which is
                // no news about when it ended since: the store's end stands. A new entry ends
                // when the file was written, so importing never starts a timer.
                let end: Date?
                if let rowEnd = row.end {
                    end = rowEnd.wholeSeconds
                } else if let existing {
                    end = existing.end
                } else if let seconds = row.durationSeconds {
                    end = start.addingTimeInterval(TimeInterval(seconds))
                } else {
                    throw StoreError.missingDuration
                }
                if let end, end < start { throw StoreError.endBeforeStart }

                if let existing {
                    if existing.typeID == type.id, existing.start == start, existing.end == end,
                       existing.comment == row.comment, existing.approximate == row.approximate {
                        outcome.unchangedEntries += 1
                        continue
                    }
                    // A row with no end leaves a timer still running here running; moving it to
                    // another type would start or stop timers the file says nothing about.
                    if existing.isRunning, end == nil, existing.typeID != type.id {
                        throw StoreError.cannotMoveRunningEntry(existing.id)
                    }
                    var updated = existing
                    updated.typeID = type.id
                    updated.start = start
                    updated.end = end
                    updated.comment = row.comment
                    updated.approximate = row.approximate
                    try applyUpdate(updated, replacing: existing)
                    outcome.updatedEntries += 1
                } else {
                    try insert.run([.uuid(row.id ?? UUID()), .uuid(type.id), .date(start), .date(end),
                                    .text(row.comment), .bool(row.approximate)])
                    outcome.newEntries += 1
                }
            } catch let error as StoreError {
                throw StoreError.csvRow(line: row.line, error)
            } catch let error as SQLiteError {
                throw StoreError.csvRow(line: row.line, .database(error))
            }
        }
        // The file describes a final state, so the linked-timer rule is judged once, after every
        // row: a parent ended before a running child's start is restarted only if no later row
        // ends that child. A row cannot make an archived type run (`applyUpdate` refuses it and
        // new entries never run), so this can only restart parents.
        try enforceTimerRules()
        return outcome
    }

    /// The row's type, created (with its parent if needed) when no type has that name.
    /// For an existing type the row's parent name is ignored.
    private func csvType(for row: CSVEntryRow, known: inout [String: ActivityType],
                         newTypeNames: inout [String]) throws -> ActivityType {
        let name = row.typeName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw StoreError.emptyTypeName }
        let key = Self.nameKey(name)
        if let type = known[key] { return type }

        var parent: ActivityType?
        let parentName = row.parentName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !parentName.isEmpty {
            let parentKey = Self.nameKey(parentName)
            if parentKey == key { throw StoreError.wouldNestMoreThanOneLevel }
            if let existing = known[parentKey] {
                if existing.parentID != nil { throw StoreError.wouldNestMoreThanOneLevel }
                if existing.isArchived { throw StoreError.typeIsArchived(existing.id) }
                parent = existing
            } else {
                let created = try insertType(name: parentName, parentID: nil, colorHex: nil, batchID: nil)
                known[parentKey] = created
                newTypeNames.append(parentName)
                parent = created
            }
        }
        let type = try insertType(name: name, parentID: parent?.id, colorHex: nil, batchID: nil)
        known[key] = type
        newTypeNames.append(name)
        return type
    }
}
