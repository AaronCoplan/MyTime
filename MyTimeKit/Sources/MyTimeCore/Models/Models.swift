import Foundation

/// A kind of time you track, such as "Work". Types nest one level: a type with a
/// `parentID` is a child, and a child can never itself be a parent.
public struct ActivityType: Identifiable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var parentID: UUID?
    /// "#RRGGBB", upper case.
    public var colorHex: String
    /// Position among siblings (top-level types, or the children of one parent).
    public var sortOrder: Int
    public var archivedAt: Date?

    public init(id: UUID = UUID(), name: String, parentID: UUID? = nil, colorHex: String,
                sortOrder: Int = 0, archivedAt: Date? = nil) {
        self.id = id
        self.name = name
        self.parentID = parentID
        self.colorHex = colorHex
        self.sortOrder = sortOrder
        self.archivedAt = archivedAt
    }

    public var isArchived: Bool { archivedAt != nil }
}

/// One stretch of time on one type. `end == nil` means the timer is still running.
/// All timestamps are whole seconds.
public struct Entry: Identifiable, Hashable, Sendable {
    public var id: UUID
    public var typeID: UUID
    public var start: Date
    public var end: Date?
    public var comment: String
    /// True when the clock times were reconstructed by an import rather than recorded.
    public var approximate: Bool
    public var importBatchID: UUID?

    public init(id: UUID = UUID(), typeID: UUID, start: Date, end: Date? = nil, comment: String = "",
                approximate: Bool = false, importBatchID: UUID? = nil) {
        self.id = id
        self.typeID = typeID
        self.start = start
        self.end = end
        self.comment = comment
        self.approximate = approximate
        self.importBatchID = importBatchID
    }

    public var isRunning: Bool { end == nil }

    /// The entry's span, with a running entry treated as ending at `now`.
    public func interval(now: Date) -> DateInterval {
        let stop = end ?? now
        return DateInterval(start: start, end: max(start, stop))
    }
}

/// One undoable import of an aTimeLogger export.
public struct ImportBatch: Identifiable, Hashable, Sendable {
    public var id: UUID
    /// Currently always "atimelogger".
    public var source: String
    public var fileName: String
    public var fileSHA256: String
    public var importedAt: Date
    public var entryCount: Int

    public init(id: UUID = UUID(), source: String, fileName: String, fileSHA256: String,
                importedAt: Date, entryCount: Int) {
        self.id = id
        self.source = source
        self.fileName = fileName
        self.fileSHA256 = fileSHA256
        self.importedAt = importedAt
        self.entryCount = entryCount
    }
}

public extension Date {
    /// The same instant with any fraction of a second dropped. Everything stored is whole seconds.
    var wholeSeconds: Date { Date(timeIntervalSince1970: timeIntervalSince1970.rounded(.down)) }
}

/// The colors a type can have, in the order new types receive them.
public enum TypePalette {
    public static let colors: [(hex: String, name: String)] = [
        ("#2456C2", "Blue"), ("#E8892A", "Orange"), ("#0F8F84", "Teal"), ("#7A4FC4", "Purple"),
        ("#B8336A", "Pink"), ("#5E6B1F", "Olive"), ("#4A5568", "Slate"),
    ]

    /// The first palette color not in `used`, or the least used one once all are taken.
    public static func nextColor(used: [String]) -> String {
        let counts = Dictionary(grouping: used.map { $0.uppercased() }, by: { $0 }).mapValues(\.count)
        if let free = colors.first(where: { counts[$0.hex] == nil }) { return free.hex }
        return colors.min { (counts[$0.hex] ?? 0) < (counts[$1.hex] ?? 0) }!.hex
    }
}

public extension Array where Element == ActivityType {
    /// Display order: each top-level type followed by its children, both by `sortOrder` then name.
    /// Archived types are left out unless `includeArchived` is true, in which case they come last.
    func orderedForDisplay(includeArchived: Bool = false) -> [ActivityType] {
        func ordered(_ list: [ActivityType]) -> [ActivityType] {
            list.sorted { ($0.sortOrder, $0.name.lowercased()) < ($1.sortOrder, $1.name.lowercased()) }
        }
        func tree(_ list: [ActivityType]) -> [ActivityType] {
            let ids = Set(list.map(\.id))
            let tops = ordered(list.filter { $0.parentID == nil || !ids.contains($0.parentID!) })
            return tops.flatMap { top in [top] + ordered(list.filter { $0.parentID == top.id }) }
        }
        let active = tree(filter { !$0.isArchived })
        return includeArchived ? active + ordered(filter(\.isArchived)) : active
    }
}
