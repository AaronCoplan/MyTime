import Foundation

/// Every problem found in a MyTime CSV file, each with its line, so a person can fix them in one go.
public struct MyTimeCSVError: Error, Hashable, Sendable, CustomStringConvertible {
    public struct Issue: Hashable, Sendable, CustomStringConvertible {
        public enum Kind: Hashable, Sendable {
            case notUTF8
            case malformedCSV(CSVError.Kind)
            case wrongHeader
            case wrongColumnCount(expected: Int, found: Int)
            case badID(String)
            case duplicateID(firstLine: Int)
            case emptyTypeName
            /// `column` is `start` or `end`.
            case badTimestamp(column: String, value: String)
            case endBeforeStart
            case badApproximate(String)
            /// A row with no end needs its `duration` as `H:MM:SS`.
            case badDuration(String)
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
            case .wrongHeader: "header must be \(MyTimeCSV.header.joined(separator: ","))"
            case let .wrongColumnCount(expected, found): "\(found) columns, expected \(expected)"
            case let .badID(value): "invalid id \"\(value)\""
            case let .duplicateID(firstLine): "id already used on line \(firstLine)"
            case .emptyTypeName: "empty type"
            case let .badTimestamp(column, value): "invalid \(column) \"\(value)\""
            case .endBeforeStart: "end is before start"
            case let .badApproximate(value): "invalid approximate \"\(value)\""
            case let .badDuration(value): "invalid duration \"\(value)\""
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

/// MyTime's own CSV format, with permanent entry ids so a file can be edited and imported back.
public enum MyTimeCSV {
    public static let header = ["id", "type", "parent", "start", "end", "duration", "comment", "approximate"]

    /// Oldest start first. `duration` is for a person reading the file; a running entry measures up
    /// to `now`. Entries whose type is not in `types` are written with the type id as the type name,
    /// so nothing is dropped and the file still reads back.
    public static func encode(entries: [Entry], types: [ActivityType], timeZone: TimeZone, now: Date) -> String {
        let byID = Dictionary(types.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let sorted = entries.sorted {
            ($0.start, $0.id.uuidString) < ($1.start, $1.id.uuidString)
        }
        var rows: [[String]] = [header]
        rows.reserveCapacity(sorted.count + 1)
        for entry in sorted {
            let type = byID[entry.typeID]
            let parent = type?.parentID.flatMap { byID[$0] }
            let start = entry.start.wholeSeconds
            let end = entry.end?.wholeSeconds
            let seconds = Int((end ?? now.wholeSeconds).timeIntervalSince(start))
            rows.append([
                entry.id.uuidString,
                type?.name ?? entry.typeID.uuidString,
                parent?.name ?? "",
                Timestamp.format(start, timeZone: timeZone),
                end.map { Timestamp.format($0, timeZone: timeZone) } ?? "",
                Timestamp.clock(seconds),
                entry.comment,
                entry.approximate ? "true" : "false",
            ])
        }
        return CSV.serialize(rows)
    }

    /// Strict: collects every problem and throws them together. Blank lines are skipped. The
    /// `duration` column is read only for rows with no end (into `durationSeconds`), and must
    /// then be `H:MM:SS`; for other rows it is ignored.
    public static func decode(_ data: Data) throws -> [CSVEntryRow] {
        guard let text = data.utf8TextDroppingBOM else {
            throw MyTimeCSVError(issues: [.init(line: 1, kind: .notUTF8)])
        }
        let records: [CSV.Record]
        do {
            records = try CSV.records(text)
        } catch let error as CSVError {
            throw MyTimeCSVError(issues: [.init(line: error.line, kind: .malformedCSV(error.kind))])
        }
        guard let first = records.first, first.fields == header else {
            throw MyTimeCSVError(issues: [.init(line: records.first?.line ?? 1, kind: .wrongHeader)])
        }

        var issues: [MyTimeCSVError.Issue] = []
        var rows: [CSVEntryRow] = []
        var firstLineForID: [UUID: Int] = [:]

        for record in records.dropFirst() {
            let line = record.line
            let f = record.fields
            if f == [""] { continue }
            guard f.count == header.count else {
                issues.append(.init(line: line, kind: .wrongColumnCount(expected: header.count, found: f.count)))
                continue
            }
            let before = issues.count

            var id: UUID?
            let idText = f[0].trimmingCharacters(in: .whitespaces)
            if !idText.isEmpty {
                if let parsed = UUID(uuidString: idText) {
                    if let firstLine = firstLineForID[parsed] {
                        issues.append(.init(line: line, kind: .duplicateID(firstLine: firstLine)))
                    } else {
                        firstLineForID[parsed] = line
                    }
                    id = parsed
                } else {
                    issues.append(.init(line: line, kind: .badID(f[0])))
                }
            }

            let typeName = f[1].trimmingCharacters(in: .whitespacesAndNewlines)
            if typeName.isEmpty { issues.append(.init(line: line, kind: .emptyTypeName)) }
            let parentText = f[2].trimmingCharacters(in: .whitespacesAndNewlines)

            let start = Timestamp.parse(f[3])
            if start == nil { issues.append(.init(line: line, kind: .badTimestamp(column: "start", value: f[3]))) }
            var end: Date?
            if !f[4].isEmpty {
                end = Timestamp.parse(f[4])
                if end == nil { issues.append(.init(line: line, kind: .badTimestamp(column: "end", value: f[4]))) }
            }
            if let start, let end, end < start { issues.append(.init(line: line, kind: .endBeforeStart)) }

            // A running entry's duration says when the file was written, which is when the
            // entry ends if it is new to the store; otherwise the column is only for people.
            var durationSeconds: Int?
            if f[4].isEmpty {
                durationSeconds = Timestamp.parseClock(f[5])
                if durationSeconds == nil { issues.append(.init(line: line, kind: .badDuration(f[5]))) }
            }

            let approximate: Bool
            switch f[7].trimmingCharacters(in: .whitespaces).lowercased() {
            case "true": approximate = true
            case "false", "": approximate = false
            default:
                approximate = false
                issues.append(.init(line: line, kind: .badApproximate(f[7])))
            }

            guard issues.count == before, let start else { continue }
            rows.append(CSVEntryRow(line: line, id: id, typeName: typeName,
                                    parentName: parentText.isEmpty ? nil : parentText,
                                    start: start.wholeSeconds, end: end?.wholeSeconds,
                                    comment: f[6], approximate: approximate, durationSeconds: durationSeconds))
        }
        if !issues.isEmpty { throw MyTimeCSVError(issues: issues) }
        return rows
    }
}
