import Foundation
import MyTimeCore

/// The aTimeLogger preview: which of the file's types already exist, which would be created,
/// and which can be nested under another, plus the numbers for the tiles.
struct ATimeLoggerPreview {
    enum Placement: Equatable {
        /// A type with this name (ignoring case) is already in the database; its entries go there.
        case existing
        case topLevel
        /// A new type that can go under `parent`, which is new in this file or an existing top-level type.
        case nestable(parent: String)
    }

    struct Row: Identifiable, Equatable {
        var name: String
        var entryCount: Int
        var placement: Placement
        var id: String { name }
    }

    let file: ATimeLoggerImport
    let rows: [Row]
    private let existingByKey: [String: ActivityType]

    init(_ file: ATimeLoggerImport, existingTypes: [ActivityType]) {
        self.file = file
        var existing: [String: ActivityType] = [:]
        for type in existingTypes { existing[Self.key(type.name)] = type }
        existingByKey = existing
        let fileKeys = Set(file.types.map { Self.key($0.name) })
        rows = file.types.map { summary in
            let placement: Placement
            if existing[Self.key(summary.name)] != nil {
                placement = .existing
            } else if let parent = summary.suggestedParentName,
                      Self.canNest(under: parent, existing: existing, fileKeys: fileKeys) {
                placement = .nestable(parent: parent)
            } else {
                placement = .topLevel
            }
            return Row(name: summary.name, entryCount: summary.entryCount, placement: placement)
        }
    }

    /// Names of the rows whose "Nest under" box starts checked: all of them.
    var defaultNesting: Set<String> {
        Set(rows.compactMap { if case .nestable = $0.placement { $0.name } else { nil } })
    }

    var entryCount: Int { file.entries.count }

    var typesToCreate: Int { rows.count { $0.placement != .existing } }

    /// The child-to-parent map for `Store.applyATimeLoggerImport`, from the checked rows.
    func parents(nesting: Set<String>) -> [String: String] {
        var result: [String: String] = [:]
        for row in rows where nesting.contains(row.name) {
            if case .nestable(let parent) = row.placement {
                // A parent that is itself being nested would make two levels, which the store refuses.
                // The importer never suggests that, so this only guards against a future change there.
                if nesting.contains(parent) { continue }
                result[row.name] = parent
            }
        }
        return result
    }

    /// The color each row's type has or will get. New types take palette colors in the order the
    /// store creates them: top-level types first, then children, each in file order.
    func colors(nesting: Set<String>) -> [String: String] {
        var result: [String: String] = [:]
        var used = existingByKey.values.map(\.colorHex)
        for row in rows where row.placement == .existing {
            result[row.name] = existingByKey[Self.key(row.name)]?.colorHex
        }
        let parents = parents(nesting: nesting)
        let created = rows.filter { $0.placement != .existing }
        for row in created.filter({ parents[$0.name] == nil }) + created.filter({ parents[$0.name] != nil }) {
            let color = TypePalette.nextColor(used: used)
            used.append(color)
            result[row.name] = color
        }
        return result
    }

    /// "2021 to 2024", or one year.
    func yearSpan(calendar: Calendar) -> String {
        guard let first = file.firstDay, let last = file.lastDay else { return "—" }
        let from = calendar.component(.year, from: first)
        let to = calendar.component(.year, from: last)
        return from == to ? "\(from)" : "\(from) to \(to)"
    }

    /// "Mar 4, 2021 to Jun 28, 2024", or one day.
    func dateRange(calendar: Calendar, locale: Locale = .autoupdatingCurrent) -> String {
        guard let first = file.firstDay, let last = file.lastDay else { return "" }
        let style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
            .month(.abbreviated).day().year()
        if calendar.isDate(first, inSameDayAs: last) { return first.formatted(style) }
        return "\(first.formatted(style)) to \(last.formatted(style))"
    }

    /// An existing parent must be top level and not archived, or the store refuses the import.
    private static func canNest(under parent: String, existing: [String: ActivityType], fileKeys: Set<String>) -> Bool {
        if let type = existing[key(parent)] { return type.parentID == nil && !type.isArchived }
        return fileKeys.contains(key(parent))
    }

    private static func key(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}
