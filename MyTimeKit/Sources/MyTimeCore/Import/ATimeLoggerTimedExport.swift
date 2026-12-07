import CryptoKit
import Foundation

/// aTimeLogger's export with clock times: `type,start,finish,comment,tags`, one row per entry.
///
/// Start and finish are wall-clock times with no zone, `2025-01-15T09:10:30`, and the seconds are
/// left off when they are zero. They are read in the time zone the caller gives. Nothing is laid
/// out or moved: entries of one type that overlap in the file overlap after the import too.
///
/// The file lists entries newest first. That order is used for one thing only: to tell the two
/// occurrences of a reading apart in the hour that repeats when clocks go back.
extension ATimeLoggerImporter {
    static let timedColumns = ["type", "start", "finish"]

    struct TimedEntry: Hashable {
        var line: Int
        var typeName: String
        /// Unix seconds.
        var start: Int
        var end: Int
        var comment: String
    }

    /// The entry rows in file order. Blank rows are skipped; every other row must be an entry, and
    /// each one that is not is reported with its line.
    static func readTimedEntries(_ rows: ArraySlice<CSV.Record>, zone: TimeZone) throws -> [TimedEntry] {
        guard let header = rows.first, headerNames(rows).starts(with: timedColumns) else {
            throw ATimeLoggerImportError(issues: [.init(line: rows.first?.line ?? 1, kind: .wrongHeader)])
        }
        var issues: [ATimeLoggerImportError.Issue] = []
        var read: [(line: Int, typeName: String, start: WallTime, finish: WallTime, comment: String)] = []
        for record in rows.dropFirst() {
            let line = record.line
            let f = record.fields.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            if f.allSatisfy(\.isEmpty) { continue }
            guard f.count >= 3 else {
                issues.append(.init(line: line, kind: .missingColumns(found: f.count, expected: 3)))
                continue
            }
            let before = issues.count
            if f[0].isEmpty { issues.append(.init(line: line, kind: .emptyTypeName)) }
            let start = WallTime(f[1])
            if start == nil { issues.append(.init(line: line, kind: .badTime(column: "start", value: record.fields[1]))) }
            let finish = WallTime(f[2])
            if finish == nil { issues.append(.init(line: line, kind: .badTime(column: "finish", value: record.fields[2]))) }
            guard issues.count == before, let start, let finish else { continue }
            read.append((line, f[0], start, finish, record.fields.count > 3 ? record.fields[3] : ""))
        }

        // Oldest first, so each entry knows where the one recorded before it started.
        let clock = WallClock(zone: zone)
        var entries: [TimedEntry] = []
        var earlierStart: Int?
        for row in read.reversed() {
            guard let span = clock.span(from: row.start, to: row.finish, notBefore: earlierStart) else {
                issues.append(.init(line: row.line, kind: .finishBeforeStart))
                continue
            }
            earlierStart = span.start
            entries.append(TimedEntry(line: row.line, typeName: row.typeName, start: span.start, end: span.end,
                                      comment: row.comment))
        }
        entries.reverse()
        if !issues.isEmpty {
            // Line order; a line's own issues stay in the order they were found.
            let inLineOrder = issues.enumerated().sorted { ($0.element.line, $0.offset) < ($1.element.line, $1.offset) }
            throw ATimeLoggerImportError(issues: inLineOrder.map(\.element))
        }
        if entries.isEmpty {
            throw ATimeLoggerImportError(issues: [.init(line: header.line + 1, kind: .noEntries)])
        }
        return entries
    }

    /// `entries` in file order, which is newest first.
    static func timedImport(_ entries: [TimedEntry], data: Data, text: String, fileName: String, zone: TimeZone)
        -> ATimeLoggerImport
    {
        // Oldest first. Entries that start in the same second keep the order they were recorded in,
        // which is the reverse of the file's.
        let chronological = Array(entries.reversed().enumerated())
            .sorted { ($0.element.start, $0.offset) < ($1.element.start, $1.offset) }
            .map(\.element)

        // Grouped as the store groups names, ignoring case; the earliest spelling is the name.
        var typeIndexByKey: [String: Int] = [:]
        var typeNames: [String] = []
        for entry in chronological {
            let key = entry.typeName.lowercased()
            if typeIndexByKey[key] == nil {
                typeIndexByKey[key] = typeNames.count
                typeNames.append(entry.typeName)
            }
        }

        var spansByType = Array(repeating: [(start: Int, end: Int)](), count: typeNames.count)
        var placed: [ATimeLoggerImport.PlacedEntry] = []
        placed.reserveCapacity(chronological.count)
        for entry in chronological {
            let typeIndex = typeIndexByKey[entry.typeName.lowercased()]!
            spansByType[typeIndex].append((entry.start, entry.end))
            placed.append(.init(typeName: typeNames[typeIndex],
                                start: Date(timeIntervalSince1970: TimeInterval(entry.start)),
                                end: Date(timeIntervalSince1970: TimeInterval(entry.end)),
                                comment: entry.comment))
        }
        let types = summarize(typeNames: typeNames, intervalsByType: spansByType.map(union),
                              entryCounts: spansByType.map(\.count))

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        func day(_ seconds: Int) -> Date { calendar.startOfDay(for: Date(timeIntervalSince1970: TimeInterval(seconds))) }
        return ATimeLoggerImport(
            fileName: fileName,
            fileSHA256: SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined(),
            lineCount: physicalLineCount(text),
            types: types,
            entries: placed,
            firstDay: chronological.first.map { day($0.start) },
            // An entry that stops at midnight has no time on the next day.
            lastDay: chronological.map { $0.end > $0.start ? $0.end - 1 : $0.end }.max().map(day),
            crossMidnightCount: chronological.count { $0.end > $0.start && day($0.end - 1) != day($0.start) },
            dateMismatchCount: 0,
            hasClockTimes: true)
    }

    /// `spans` in start order. Overlapping and touching spans are merged.
    static func union(_ spans: [(start: Int, end: Int)]) -> [(start: Int, end: Int)] {
        var merged: [(start: Int, end: Int)] = []
        for span in spans {
            if let last = merged.last, span.start <= last.end {
                merged[merged.count - 1].end = max(last.end, span.end)
            } else {
                merged.append(span)
            }
        }
        return merged
    }
}

/// A time as the file writes it.
enum WallTime: Hashable {
    /// A wall-clock reading with no zone: seconds since 1970-01-01 00:00 on that clock.
    case local(Int)
    /// A time written with `Z` or a numeric offset, which names one instant: unix seconds.
    case instant(Int)

    /// `yyyy-MM-dd`, then `T` or a space, then `HH:mm` or `HH:mm:ss`. A fraction after the seconds
    /// is dropped. A zone may follow, as `Timestamp.parse` reads it. Nil for anything else.
    init?(_ text: String) {
        let b = Array(text.utf8)
        guard b.count >= 16,
              let year = Timestamp.digits(b, 0, 4), b[4] == UInt8(ascii: "-"),
              let month = Timestamp.digits(b, 5, 2), b[7] == UInt8(ascii: "-"),
              let day = Timestamp.digits(b, 8, 2), b[10] == UInt8(ascii: "T") || b[10] == UInt8(ascii: " "),
              let hour = Timestamp.digits(b, 11, 2), b[13] == UInt8(ascii: ":"),
              let minute = Timestamp.digits(b, 14, 2),
              (1...12).contains(month), (1...Timestamp.daysInMonth(year: year, month: month)).contains(day),
              hour < 24, minute < 60
        else { return nil }
        var i = 16
        var second = 0
        if i < b.count, b[i] == UInt8(ascii: ":") {
            guard let value = Timestamp.digits(b, 17, 2), value < 60 else { return nil }
            second = value
            i = 19
        }
        if i == 19, i < b.count, b[i] == UInt8(ascii: ".") {
            let fractionStart = i + 1
            i = fractionStart
            while i < b.count, Timestamp.isDigit(b[i]) { i += 1 }
            guard i > fractionStart else { return nil }
        }
        if i == b.count {
            self = .local(Timestamp.days(fromCivil: year, month, day) * 86_400 + hour * 3600 + minute * 60 + second)
            return
        }
        // What is left must be a zone. A fraction here would be one that follows the minutes.
        guard b[i] != UInt8(ascii: ".") else { return nil }
        let canonical = String(decoding: b[0..<16], as: UTF8.self) + (second < 10 ? ":0" : ":") + String(second)
            + String(decoding: b[i...], as: UTF8.self)
        guard let date = Timestamp.parse(canonical) else { return nil }
        self = .instant(Int(date.timeIntervalSince1970))
    }
}

/// Turns wall-clock readings in one time zone into instants.
struct WallClock {
    let zone: TimeZone

    /// The instants at which the zone's clocks show `reading`, earliest first: one on most days,
    /// two in the hour that repeats when clocks go back, none in the hour skipped when they go
    /// forward.
    func instants(showing reading: Int) -> [Int] {
        var found: [Int] = []
        // A day either side of the reading is past any change of offset that could affect it.
        for probe in [reading - 86_400, reading + 86_400] {
            let instant = reading - offset(at: probe)
            if offset(at: instant) == offset(at: probe), !found.contains(instant) { found.append(instant) }
        }
        return found.sorted()
    }

    /// The instants a reading can stand for, earliest first; never empty. A reading the clocks
    /// skipped is taken with the offset in force after the change and with the one before it, so
    /// 02:30 on a night the clocks go from 02:00 to 03:00 is 01:30 or 03:30.
    func candidates(for reading: Int) -> [Int] {
        let found = instants(showing: reading)
        if !found.isEmpty { return found }
        let after = reading - offset(at: reading + 86_400), before = reading - offset(at: reading - 86_400)
        return after == before ? [after] : [min(after, before), max(after, before)]
    }

    /// The start and end of an entry, or nil when the finish cannot be at or after the start.
    ///
    /// A reading in a repeated or a skipped hour can stand for two instants. The start and finish
    /// are then chosen together, so that the entry is as long as the difference between its two
    /// readings, or as near to that as can be: an entry is taken to span the change of clocks only
    /// when its times say it does. 01:50 to 01:10 on the night the clocks go back is twenty minutes.
    ///
    /// Where that leaves a choice, the start is the earliest one that is not before `earlierStart`,
    /// the start of the entry recorded before this one, and failing that the earliest.
    func span(from start: WallTime, to finish: WallTime, notBefore earlierStart: Int? = nil) -> (start: Int, end: Int)? {
        var length: Int?
        if case let .local(from) = start, case let .local(to) = finish { length = to - from }
        var best: (start: Int, end: Int)?
        var bestRank = (0, 0, 0, 0)
        for begin in candidates(start) {
            for end in candidates(finish) where end >= begin {
                let rank = (length.map { abs(end - begin - $0) } ?? 0,
                            earlierStart.map { begin < $0 ? 1 : 0 } ?? 0, begin, end)
                if best == nil || rank < bestRank {
                    best = (begin, end)
                    bestRank = rank
                }
            }
        }
        return best
    }

    private func candidates(_ time: WallTime) -> [Int] {
        switch time {
        case let .instant(seconds): [seconds]
        case let .local(reading): candidates(for: reading)
        }
    }

    private func offset(at seconds: Int) -> Int {
        zone.secondsFromGMT(for: Date(timeIntervalSince1970: TimeInterval(seconds)))
    }
}
