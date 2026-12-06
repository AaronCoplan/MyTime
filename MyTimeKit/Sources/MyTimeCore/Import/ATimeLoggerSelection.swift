import Foundation

extension ATimeLoggerImport {
    /// This import without the types named in `excluded` and without their entries. Names match
    /// ignoring case and surrounding spaces, the way the store matches type names.
    ///
    /// Every remaining entry keeps the clock time it has here, so leaving a type out never moves
    /// the others. `firstDay` and `lastDay` are taken from the remaining entries, read in
    /// `calendar`. The file's name, hash and line count stay as they are, and so do the two
    /// diagnostic counts, which describe how the whole file was read. A remaining type's
    /// `suggestedParentName` may name a type that was left out.
    public func excluding(typeNames excluded: Set<String>, calendar: Calendar) -> ATimeLoggerImport {
        let excludedKeys = Set(excluded.map(Store.nameKey))
        guard types.contains(where: { excludedKeys.contains(Store.nameKey($0.name)) })
            || entries.contains(where: { excludedKeys.contains(Store.nameKey($0.typeName)) })
        else { return self }

        // A file has few distinct names and many entries, so each name is keyed once.
        var isExcludedByName: [String: Bool] = [:]
        func isExcluded(_ name: String) -> Bool {
            if let known = isExcludedByName[name] { return known }
            let result = excludedKeys.contains(Store.nameKey(name))
            isExcludedByName[name] = result
            return result
        }

        var result = self
        result.types = types.filter { !isExcluded($0.name) }
        result.entries = entries.filter { !isExcluded($0.typeName) }
        result.firstDay = result.entries.map(\.start).min().map { calendar.startOfDay(for: $0) }
        result.lastDay = result.entries.map(\.end).max().map { calendar.startOfDay(for: $0) }
        return result
    }
}
