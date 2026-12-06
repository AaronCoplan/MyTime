import Foundation
import MyTimeCore

/// The aTimeLogger preview: which of the file's types are checked for import, which already
/// exist, which would be created and which can be nested under another, plus the numbers for the
/// tiles. Everything but `file` and the list of rows describes the checked types only.
struct ATimeLoggerPreview {
    enum Placement: Equatable {
        /// A type with this name (ignoring case) is already in the database; its entries go there.
        case existing
        case topLevel
        /// A new type that can go under `parent`, which is an existing top-level type or a new one
        /// this import creates. A parent that is left out of the import is not one of those.
        case nestable(parent: String)
    }

    struct Row: Identifiable, Equatable {
        var name: String
        var entryCount: Int
        /// Whether the row's box is checked. An unchecked type and its entries are left out.
        var isIncluded: Bool
        var placement: Placement
        var id: String { name }
    }

    /// The whole file, whatever is checked.
    let file: ATimeLoggerImport
    /// What Import adds: the file without the unchecked types.
    let selection: ATimeLoggerImport
    /// Every type in the file, checked or not.
    let rows: [Row]
    private let existingByKey: [String: ActivityType]

    /// `excluded` holds the names of the unchecked rows.
    init(_ file: ATimeLoggerImport, existingTypes: [ActivityType], excluded: Set<String> = [], calendar: Calendar) {
        self.file = file
        selection = file.excluding(typeNames: excluded, calendar: calendar)
        var existing: [String: ActivityType] = [:]
        for type in existingTypes { existing[Self.key(type.name)] = type }
        existingByKey = existing
        let includedKeys = Set(selection.types.map { Self.key($0.name) })
        rows = file.types.map { summary in
            let placement: Placement
            if existing[Self.key(summary.name)] != nil {
                placement = .existing
            } else if let parent = summary.suggestedParentName,
                      Self.canNest(under: parent, existing: existing, includedKeys: includedKeys) {
                placement = .nestable(parent: parent)
            } else {
                placement = .topLevel
            }
            return Row(name: summary.name, entryCount: summary.entryCount,
                       isIncluded: includedKeys.contains(Self.key(summary.name)), placement: placement)
        }
    }

    /// Names of the rows whose "Nest under" box starts checked: all that have one.
    var defaultNesting: Set<String> {
        Set(rows.compactMap { if case .nestable = $0.placement { $0.name } else { nil } })
    }

    var entryCount: Int { selection.entries.count }

    var typesToCreate: Int { rows.count { $0.isIncluded && $0.placement != .existing } }

    /// The child-to-parent map for `Store.applyATimeLoggerImport`: the included rows whose
    /// "Nest under" box is checked.
    func parents(nesting: Set<String>) -> [String: String] {
        var result: [String: String] = [:]
        for row in rows where row.isIncluded && nesting.contains(row.name) {
            if case .nestable(let parent) = row.placement {
                // A parent that is itself being nested would make two levels, which the store refuses.
                // The importer never suggests that, so this only guards against a future change there.
                if nesting.contains(parent) { continue }
                result[row.name] = parent
            }
        }
        return result
    }

    /// The color each included row's type has or will get. New types take palette colors in the
    /// order the file lists them, which is how the store assigns them, whatever the nesting. A row
    /// that is left out has no entry here.
    func colors(nesting: Set<String>) -> [String: String] {
        var result: [String: String] = [:]
        var used = existingByKey.values.map(\.colorHex)
        for row in rows where row.isIncluded && row.placement == .existing {
            result[row.name] = existingByKey[Self.key(row.name)]?.colorHex
        }
        for row in rows where row.isIncluded && row.placement != .existing {
            let color = TypePalette.nextColor(used: used)
            used.append(color)
            result[row.name] = color
        }
        return result
    }

    /// "2021 to 2024", or one year.
    func yearSpan(calendar: Calendar) -> String {
        guard let first = selection.firstDay, let last = selection.lastDay else { return "—" }
        let from = calendar.component(.year, from: first)
        let to = calendar.component(.year, from: last)
        return from == to ? "\(from)" : "\(from) to \(to)"
    }

    /// "Mar 4, 2021 to Jun 28, 2024", or one day.
    func dateRange(calendar: Calendar, locale: Locale = .autoupdatingCurrent) -> String {
        guard let first = selection.firstDay, let last = selection.lastDay else { return "" }
        let style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
            .month(.abbreviated).day().year()
        if calendar.isDate(first, inSameDayAs: last) { return first.formatted(style) }
        return "\(first.formatted(style)) to \(last.formatted(style))"
    }

    /// An existing parent must be top level and not archived, or the store refuses the import.
    private static func canNest(under parent: String, existing: [String: ActivityType], includedKeys: Set<String>) -> Bool {
        if let type = existing[key(parent)] { return type.parentID == nil && !type.isArchived }
        return includedKeys.contains(key(parent))
    }

    private static func key(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}
