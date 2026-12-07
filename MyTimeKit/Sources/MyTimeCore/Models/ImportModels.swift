import Foundation

/// One validated row of a MyTime CSV file, ready to be applied to the store.
public struct CSVEntryRow: Hashable, Sendable {
    /// 1-based line number in the file, for error messages.
    public var line: Int
    /// `nil` when the id column was blank: the store mints a new id.
    public var id: UUID?
    public var typeName: String
    /// `nil` when the type is top level.
    public var parentName: String?
    public var start: Date
    /// `nil` for an entry that was running when the file was written.
    public var end: Date?
    public var comment: String
    public var approximate: Bool
    /// The `duration` column in seconds, read only for a row with no end: how long the entry had
    /// run when the file was written. A new entry is imported as ending then. `nil` otherwise.
    public var durationSeconds: Int?

    public init(line: Int, id: UUID?, typeName: String, parentName: String?, start: Date, end: Date?,
                comment: String, approximate: Bool, durationSeconds: Int? = nil) {
        self.line = line
        self.id = id
        self.typeName = typeName
        self.parentName = parentName
        self.start = start
        self.end = end
        self.comment = comment
        self.approximate = approximate
        self.durationSeconds = durationSeconds
    }
}

/// What applying a set of MyTime CSV rows would do, or did.
public struct CSVImportOutcome: Hashable, Sendable {
    public var newEntries: Int
    public var updatedEntries: Int
    public var unchangedEntries: Int
    /// Names of types that do not exist yet and would be created, in file order.
    public var newTypeNames: [String]

    public init(newEntries: Int = 0, updatedEntries: Int = 0, unchangedEntries: Int = 0, newTypeNames: [String] = []) {
        self.newEntries = newEntries
        self.updatedEntries = updatedEntries
        self.unchangedEntries = unchangedEntries
        self.newTypeNames = newTypeNames
    }
}

/// A parsed aTimeLogger export. One kind of export gives each entry's start and finish times, and
/// then `entries` are what was recorded. The other carries a date and a duration per entry but no
/// time of day, and then `start` and `end` are a plausible layout, not a record.
public struct ATimeLoggerImport: Hashable, Sendable {
    public struct TypeSummary: Hashable, Sendable {
        public var name: String
        public var entryCount: Int
        /// Time covered by the type's entries. Entries of one type that overlap, which only a
        /// file with clock times can have, are counted once.
        public var totalSeconds: Int
        /// Another type in this file that this one looks like a child of, if any.
        public var suggestedParentName: String?

        public init(name: String, entryCount: Int, totalSeconds: Int, suggestedParentName: String?) {
            self.name = name
            self.entryCount = entryCount
            self.totalSeconds = totalSeconds
            self.suggestedParentName = suggestedParentName
        }
    }

    public struct PlacedEntry: Hashable, Sendable {
        public var typeName: String
        public var start: Date
        public var end: Date
        public var comment: String

        public init(typeName: String, start: Date, end: Date, comment: String) {
            self.typeName = typeName
            self.start = start
            self.end = end
            self.comment = comment
        }
    }

    public var fileName: String
    /// Lower-case hex SHA-256 of the file's bytes. The store refuses a second import of the same file.
    public var fileSHA256: String
    public var lineCount: Int
    /// Most entries first.
    public var types: [TypeSummary]
    /// Oldest first.
    public var entries: [PlacedEntry]
    /// Start of the first and last calendar day that has an entry.
    public var firstDay: Date?
    public var lastDay: Date?
    /// Entries whose From and To dates differ.
    public var crossMidnightCount: Int
    /// Entries that could not be placed on the dates the file gives them.
    public var dateMismatchCount: Int
    /// Whether the file gave each entry's clock times. False when they were laid out from dates
    /// and durations; the store marks those entries approximate.
    public var hasClockTimes: Bool

    public init(fileName: String, fileSHA256: String, lineCount: Int, types: [TypeSummary], entries: [PlacedEntry],
                firstDay: Date?, lastDay: Date?, crossMidnightCount: Int, dateMismatchCount: Int,
                hasClockTimes: Bool = false) {
        self.fileName = fileName
        self.fileSHA256 = fileSHA256
        self.lineCount = lineCount
        self.types = types
        self.entries = entries
        self.firstDay = firstDay
        self.lastDay = lastDay
        self.crossMidnightCount = crossMidnightCount
        self.dateMismatchCount = dateMismatchCount
        self.hasClockTimes = hasClockTimes
    }
}
