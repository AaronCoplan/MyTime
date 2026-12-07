import CryptoKit
import Foundation

/// Every row of an aTimeLogger export that could not be understood, each with its line.
public struct ATimeLoggerImportError: Error, Hashable, Sendable, CustomStringConvertible {
    public struct Issue: Hashable, Sendable, CustomStringConvertible {
        public enum Kind: Hashable, Sendable {
            case notUTF8
            case malformedCSV(CSVError.Kind)
            case wrongHeader
            case noEntries
            /// Fewer columns than an entry needs: four with dates and durations, three with clock times.
            case missingColumns(found: Int, expected: Int)
            case emptyTypeName
            case badDuration(String)
            /// `column` is `From` or `To`.
            case badDate(column: String, value: String)
            case toBeforeFrom
            /// `column` is `start` or `finish`, in an export with clock times.
            case badTime(column: String, value: String)
            case finishBeforeStart
            /// A row shaped like an entry after the separator line or summary block, where
            /// entries have ended.
            case entryAfterEnd
        }

        /// 1-based line in the file.
        public var line: Int
        public var kind: Kind

        public init(line: Int, kind: Kind) {
            self.line = line
            self.kind = kind
        }

        public var description: String {
            let what = switch kind {
            case .notUTF8: "not UTF-8 text"
            case .malformedCSV(.unterminatedQuote): "unterminated quoted field"
            case .wrongHeader: "not an aTimeLogger export"
            case .noEntries: "no entries"
            case let .missingColumns(found, expected): "\(found) columns, expected at least \(expected)"
            case .emptyTypeName: "empty activity type"
            case let .badDuration(value): "invalid duration \"\(value)\""
            case let .badDate(column, value): "invalid \(column) date \"\(value)\""
            case .toBeforeFrom: "To date is before From date"
            case let .badTime(column, value):
                value.trimmingCharacters(in: .whitespaces).isEmpty ? "no \(column) time" : "invalid \(column) time \"\(value)\""
            case .finishBeforeStart: "finish is before start"
            case .entryAfterEnd: "entry after the end of the entries"
            }
            return "Line \(line): \(what)"
        }
    }

    /// In line order.
    public var issues: [Issue]

    public init(issues: [Issue]) {
        self.issues = issues
    }

    public var description: String { issues.map(\.description).joined(separator: "\n") }
}

/// Reads an aTimeLogger CSV export. aTimeLogger writes two kinds.
///
/// One has a start and a finish time per entry (`type,start,finish,…`); its entries are imported
/// as recorded. See `ATimeLoggerImporter.readTimedEntries`.
///
/// The other has a date and a duration per entry but no time of day (`Activity type,Duration,
/// From,To,…`), and its entries have to be laid out on the clock. It lists entries newest first
/// and, within a day, by start time descending across all types; that order is the only clue to
/// how entries of different types interleaved. See `ATimeLoggerLayout` for the method.
public enum ATimeLoggerImporter {
    static let requiredColumns = ["activity type", "duration", "from", "to"]

    /// Lenient about the shape of the file (BOM or not, CRLF or LF, missing trailing columns),
    /// strict about rows: every row that cannot be understood is reported, with its line.
    /// `calendar` supplies the time zone that the file's dates and wall-clock times are read in.
    /// `anchorHour` matters only to a file without clock times: it is the preferred hour for the
    /// first entry of each day.
    public static func parse(_ data: Data, fileName: String, calendar: Calendar, anchorHour: Int = 9) throws
        -> ATimeLoggerImport
    {
        guard let text = data.utf8TextDroppingBOM else {
            throw ATimeLoggerImportError(issues: [.init(line: 1, kind: .notUTF8)])
        }
        let rows = try records(text)
        if headerNames(rows).starts(with: timedColumns) {
            return timedImport(try readTimedEntries(rows, zone: calendar.timeZone), data: data, text: text,
                               fileName: fileName, zone: calendar.timeZone)
        }
        let sources = try readEntries(rows)

        // Store type names are unique ignoring case, so types are grouped the same way here;
        // otherwise two spellings could be laid out to overlap and then merge into one type.
        var typeIndexByKey: [String: Int] = [:]
        var typeNames: [String] = []
        for source in sources.reversed() {
            let key = source.typeName.lowercased()
            if typeIndexByKey[key] == nil {
                typeIndexByKey[key] = typeNames.count
                typeNames.append(source.typeName)
            }
        }

        // Newest first in the file. Reversing gives start order; the stable sort by From day only
        // matters if the file is not quite in date order, and keeps the within-day order intact.
        let chronological = Array(sources.reversed().enumerated())
            .sorted { ($0.element.fromDay, $0.offset) < ($1.element.fromDay, $1.offset) }
            .map(\.element)
        let items = chronological.map {
            ATimeLoggerLayout.Item(typeIndex: typeIndexByKey[$0.typeName.lowercased()]!, duration: $0.duration,
                                   fromDay: $0.fromDay, toDay: $0.toDay)
        }

        var clock = DayClock(timeZone: calendar.timeZone)
        let result = ATimeLoggerLayout.layout(items, clock: &clock, anchorHour: min(max(anchorHour, 0), 23))

        let placed = zip(items, result.starts).enumerated().map { index, pair in
            (index: index, typeIndex: pair.0.typeIndex, start: pair.1, end: pair.1 + pair.0.duration)
        }.sorted { ($0.start, $0.index) < ($1.start, $1.index) }

        let entries = placed.map {
            ATimeLoggerImport.PlacedEntry(
                typeName: typeNames[$0.typeIndex],
                start: Date(timeIntervalSince1970: TimeInterval($0.start)),
                end: Date(timeIntervalSince1970: TimeInterval($0.end)),
                comment: chronological[$0.index].comment)
        }

        var intervalsByType = Array(repeating: [(start: Int, end: Int)](), count: typeNames.count)
        for p in placed { intervalsByType[p.typeIndex].append((p.start, p.end)) }
        let types = summarize(typeNames: typeNames, intervalsByType: intervalsByType)

        let firstDay = sources.map(\.fromDay).min().map { Date(timeIntervalSince1970: TimeInterval(clock.start(of: $0))) }
        let lastDay = sources.map(\.toDay).max().map { Date(timeIntervalSince1970: TimeInterval(clock.start(of: $0))) }

        return ATimeLoggerImport(
            fileName: fileName,
            fileSHA256: SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined(),
            lineCount: physicalLineCount(text),
            types: types,
            entries: entries,
            firstDay: firstDay,
            lastDay: lastDay,
            crossMidnightCount: sources.count { $0.toDay != $0.fromDay },
            dateMismatchCount: result.dateMismatchCount)
    }

    struct SourceEntry: Hashable {
        var line: Int
        var typeName: String
        var duration: Int
        var fromDay: Int
        var toDay: Int
        var comment: String
    }

    /// The entry rows in file order. Blank lines are skipped wherever they are. The entries end at
    /// the first row of two or more empty fields (aTimeLogger writes a line that is just `,`) or at
    /// the summary block's own header, whichever comes first; a row after that which still looks
    /// like an entry is an error.
    static func readEntries(_ text: String) throws -> [SourceEntry] {
        try readEntries(records(text))
    }

    /// The file's records from the header on: blank lines before it are dropped.
    static func records(_ text: String) throws -> ArraySlice<CSV.Record> {
        do {
            return try CSV.records(text).drop { $0.fields == [""] }
        } catch let error as CSVError {
            throw ATimeLoggerImportError(issues: [.init(line: error.line, kind: .malformedCSV(error.kind))])
        }
    }

    /// The header's column names, trimmed and in lower case.
    static func headerNames(_ rows: ArraySlice<CSV.Record>) -> [String] {
        rows.first?.fields.map { $0.trimmingCharacters(in: .whitespaces).lowercased() } ?? []
    }

    static func readEntries(_ rows: ArraySlice<CSV.Record>) throws -> [SourceEntry] {
        guard let header = rows.first, headerNames(rows).starts(with: requiredColumns) else {
            throw ATimeLoggerImportError(issues: [.init(line: rows.first?.line ?? 1, kind: .wrongHeader)])
        }

        var issues: [ATimeLoggerImportError.Issue] = []
        var entries: [SourceEntry] = []
        var ended = false
        for record in rows.dropFirst() {
            let line = record.line
            if record.fields == [""] { continue }
            let f = record.fields.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            if ended {
                // The summary rows have two or three fields. Anything shaped like an entry after
                // the end would otherwise be dropped without a word.
                if f.count >= 4, parseDuration(f[1]) != nil, parseDay(f[2]) != nil, parseDay(f[3]) != nil {
                    issues.append(.init(line: line, kind: .entryAfterEnd))
                }
                continue
            }
            if f.allSatisfy(\.isEmpty)
                || (f.count >= 3 && f.prefix(3).map({ $0.lowercased() }) == ["activity type", "duration", "percent"]) {
                ended = true
                continue
            }
            guard f.count >= 4 else {
                issues.append(.init(line: line, kind: .missingColumns(found: f.count, expected: 4)))
                continue
            }
            let before = issues.count
            if f[0].isEmpty { issues.append(.init(line: line, kind: .emptyTypeName)) }
            let duration = parseDuration(f[1])
            if duration == nil { issues.append(.init(line: line, kind: .badDuration(record.fields[1]))) }
            let from = parseDay(f[2])
            if from == nil { issues.append(.init(line: line, kind: .badDate(column: "From", value: record.fields[2]))) }
            let to = parseDay(f[3])
            if to == nil { issues.append(.init(line: line, kind: .badDate(column: "To", value: record.fields[3]))) }
            if let from, let to, to < from { issues.append(.init(line: line, kind: .toBeforeFrom)) }
            guard issues.count == before, let duration, let from, let to else { continue }
            entries.append(SourceEntry(line: line, typeName: f[0], duration: duration, fromDay: from, toDay: to,
                                       comment: record.fields.count > 4 ? record.fields[4] : ""))
        }
        if !issues.isEmpty { throw ATimeLoggerImportError(issues: issues) }
        if entries.isEmpty {
            throw ATimeLoggerImportError(issues: [.init(line: header.line + 1, kind: .noEntries)])
        }
        return entries
    }

    /// `H:MM:SS` with any number of hour digits (aTimeLogger pads to two and exceeds 99).
    static func parseDuration(_ text: String) -> Int? {
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 3, (1...7).contains(parts[0].count), parts[1].count == 2, parts[2].count == 2,
              parts.allSatisfy({ $0.utf8.allSatisfy(Timestamp.isDigit) }),
              let h = Int(parts[0]), let m = Int(parts[1]), let s = Int(parts[2]), m < 60, s < 60
        else { return nil }
        return h * 3600 + m * 60 + s
    }

    /// `yyyy-MM-dd` as Gregorian days since 1970-01-01, or nil for anything else.
    static func parseDay(_ text: String) -> Int? {
        let b = Array(text.utf8)
        guard b.count == 10, b[4] == UInt8(ascii: "-"), b[7] == UInt8(ascii: "-"),
              let y = Timestamp.digits(b, 0, 4), let m = Timestamp.digits(b, 5, 2), let d = Timestamp.digits(b, 8, 2),
              (1...12).contains(m), (1...Timestamp.daysInMonth(year: y, month: m)).contains(d)
        else { return nil }
        return Timestamp.days(fromCivil: y, m, d)
    }

    /// Line breaks (CRLF, LF or a lone CR), plus one for a last line without a break.
    static func physicalLineCount(_ text: String) -> Int {
        var count = 0
        var previousWasCR = false
        var lastWasBreak = true
        for byte in text.utf8 {
            switch byte {
            case UInt8(ascii: "\n"):
                if !previousWasCR { count += 1 }
                previousWasCR = false
                lastWasBreak = true
            case UInt8(ascii: "\r"):
                count += 1
                previousWasCR = true
                lastWasBreak = true
            default:
                previousWasCR = false
                lastWasBreak = false
            }
        }
        return lastWasBreak ? count : count + 1
    }

    // MARK: Type summaries and suggested parents

    /// `intervalsByType` holds the time each type covers, in start order and free of overlaps:
    /// its placed entries, or their union when the file's own times make some of them overlap.
    /// `entryCounts` is given in that second case, where a type has more entries than intervals.
    static func summarize(typeNames: [String], intervalsByType: [[(start: Int, end: Int)]], entryCounts: [Int]? = nil)
        -> [ATimeLoggerImport.TypeSummary]
    {
        let count = typeNames.count
        let entryCounts = entryCounts ?? intervalsByType.map(\.count)
        let totals = intervalsByType.map { $0.reduce(0) { $0 + ($1.end - $1.start) } }
        let indexByKey = Dictionary(typeNames.enumerated().map { ($1.lowercased(), $0) }, uniquingKeysWith: { a, _ in a })

        // Candidates, best first. A name of the form "X @ Y" is an explicit statement and is the
        // only candidate when it matches; otherwise every larger type holding 90% of this one's
        // time, by overlap and then the tighter fit.
        var byName = [Int?](repeating: nil, count: count)
        var byTime = [[Int]](repeating: [], count: count)
        for t in 0..<count {
            if let parentName = parentNameFromTypeName(typeNames[t]),
               let p = indexByKey[parentName.lowercased()], p != t {
                byName[t] = p
                continue
            }
            guard totals[t] > 0 else { continue }
            var found: [(index: Int, overlap: Int)] = []
            for p in 0..<count where p != t && totals[p] > totals[t] {
                let overlap = overlapSeconds(intervalsByType[t], intervalsByType[p])
                if overlap * 10 >= totals[t] * 9 { found.append((p, overlap)) }
            }
            byTime[t] = found.sorted { ($0.overlap, totals[$1.index]) > ($1.overlap, totals[$0.index]) }.map(\.index)
        }

        // Types nest one level, so a type that is suggested as a parent never gets a parent and a
        // type that gets a parent is never suggested as one. Name suggestions are settled before
        // time suggestions, and larger types before smaller ones.
        let byTotal = (0..<count).sorted { (totals[$0], typeNames[$1].lowercased()) > (totals[$1], typeNames[$0].lowercased()) }
        var final = [Int?](repeating: nil, count: count)
        var isParent = Set<Int>()
        for candidates in [{ (t: Int) in byName[t].map { [$0] } ?? [] }, { byTime[$0] }] {
            for t in byTotal where final[t] == nil && !isParent.contains(t) {
                guard let p = candidates(t).first(where: { final[$0] == nil }) else { continue }
                final[t] = p
                isParent.insert(p)
            }
        }

        return (0..<count)
            .sorted {
                (entryCounts[$0], totals[$0], typeNames[$1].lowercased())
                    > (entryCounts[$1], totals[$1], typeNames[$0].lowercased())
            }
            .map {
                ATimeLoggerImport.TypeSummary(name: typeNames[$0], entryCount: entryCounts[$0],
                                              totalSeconds: totals[$0], suggestedParentName: final[$0].map { typeNames[$0] })
            }
    }

    /// `Y` for a name of the form `X @ Y`, split at the last ` @ `.
    static func parentNameFromTypeName(_ name: String) -> String? {
        guard let range = name.range(of: " @ ", options: .backwards) else { return nil }
        let child = name[..<range.lowerBound].trimmingCharacters(in: .whitespaces)
        let parent = name[range.upperBound...].trimmingCharacters(in: .whitespaces)
        return child.isEmpty || parent.isEmpty ? nil : parent
    }

    /// Seconds covered by both lists. Each list is sorted by start and free of overlaps.
    static func overlapSeconds(_ a: [(start: Int, end: Int)], _ b: [(start: Int, end: Int)]) -> Int {
        var i = 0, j = 0, total = 0
        while i < a.count, j < b.count {
            let lo = max(a[i].start, b[j].start), hi = min(a[i].end, b[j].end)
            if hi > lo { total += hi - lo }
            if a[i].end < b[j].end { i += 1 } else { j += 1 }
        }
        return total
    }
}
