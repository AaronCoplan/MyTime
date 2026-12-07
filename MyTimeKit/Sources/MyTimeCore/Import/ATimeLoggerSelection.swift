import Foundation

extension ATimeLoggerImport {
    /// This import without the types named in `excluded` and without their entries. Names match
    /// ignoring case and surrounding spaces, the way the store matches type names.
    ///
    /// Every remaining entry keeps the clock time it has here, so leaving a type out never moves
    /// the others.
    ///
    /// `firstDay` and `lastDay` are always taken from where the remaining entries were placed,
    /// read in `calendar`, also when nothing is left out. That is where the entries will be found
    /// after importing, and it keeps the two days from changing when a type that has nothing to
    /// do with them is left out. They differ from the parser's own values, which come from the
    /// file's dates, only for a file with entries that could not be placed on their dates.
    ///
    /// The file's name, hash and line count stay as they are, and so do the two diagnostic counts,
    /// which describe how the whole file was read. A remaining type's `suggestedParentName` may
    /// name a type that was left out.
    public func excluding(typeNames excluded: Set<String>, calendar: Calendar) -> ATimeLoggerImport {
        var result = self
        if !excluded.isEmpty {
            let excludedKeys = Set(excluded.map(Store.nameKey))
            // A file has few distinct names and many entries, so each name is keyed once.
            var isExcludedByName: [String: Bool] = [:]
            func isExcluded(_ name: String) -> Bool {
                if let known = isExcludedByName[name] { return known }
                let result = excludedKeys.contains(Store.nameKey(name))
                isExcludedByName[name] = result
                return result
            }
            result.types = types.filter { !isExcluded($0.name) }
            result.entries = entries.filter { !isExcluded($0.typeName) }
        }
        result.firstDay = result.entries.map(\.start).min().map { calendar.startOfDay(for: $0) }
        // An entry that stops at midnight has no time on the next day.
        result.lastDay = result.entries.map { $0.end > $0.start ? $0.end.addingTimeInterval(-1) : $0.end }.max()
            .map { calendar.startOfDay(for: $0) }
        return result
    }
}
