import Foundation

/// Why a store operation was refused. Each case carries what a UI needs to explain it.
public enum StoreError: Error, Sendable, Hashable {
    /// The name is empty once surrounding whitespace is removed.
    case emptyTypeName
    /// Another type already has this name, ignoring case. Carries the name as given.
    case duplicateTypeName(String)
    case typeNotFound(UUID)
    /// The change would make a type both a child and a parent.
    case wouldNestMoreThanOneLevel
    /// The type still has entries, so it cannot be deleted.
    case typeHasEntries(UUID)
    /// The type still has child types.
    case typeHasChildren(UUID)
    case typeIsArchived(UUID)
    /// A type cannot be merged into itself.
    case mergeIntoSelf
    /// The type already has a running entry.
    case typeAlreadyRunning(UUID)
    /// Not "#RRGGBB".
    case invalidColor(String)
    case entryNotFound(UUID)
    case endBeforeStart
    /// This exact file (by SHA-256) was imported before.
    case fileAlreadyImported(ImportBatch)
    case importBatchNotFound(UUID)
    /// An aTimeLogger import with no entries: nothing to add, so nothing is recorded.
    case importHasNoEntries
    /// A CSV row for a new entry has neither an end nor a duration, so there is no way to know
    /// when it ended. Only rows built by hand can lack both; `MyTimeCSV.decode` never returns one.
    case missingDuration
    /// A CSV row with no end names another type than the entry's, which is still running here.
    /// Importing never moves a running timer. Carries the entry's id.
    case cannotMoveRunningEntry(UUID)
    /// A CSV row could not be applied. `line` is the row's line in the file.
    indirect case csvRow(line: Int, StoreError)
    /// The database was written by a newer version of MyTime.
    case databaseTooNew(version: Int, supported: Int)
    case notAMyTimeDatabase
    /// SQLite refused the operation, usually because a database rule caught bad data.
    case database(SQLiteError)
}
