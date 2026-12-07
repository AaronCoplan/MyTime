import Foundation
@testable import MyTimeCore

/// Synthetic aTimeLogger exports. Nothing here comes from a real export.
enum ATimeLoggerFixture {
    static let header = "Activity type,Duration,From,To,Comment,Tags"
    static let bom = Data([0xEF, 0xBB, 0xBF])

    struct Row {
        var type: String
        var seconds: Int
        var from: String
        var to: String
        var comment: String = ""
    }

    /// `rows` newest first, as aTimeLogger writes them, followed by its separator and summary block.
    static func export(_ rows: [Row], bom: Bool = true, lineEnding: String = "\n") -> Data {
        var lines = [header]
        for r in rows {
            lines.append(CSV.serialize([[r.type, duration(r.seconds), r.from, r.to, r.comment, ""]])
                .trimmingCharacters(in: .newlines))
        }
        lines.append(",")
        lines.append("Activity type,Duration,Percent")
        lines.append("Anything,01:00:00,100.00%")
        lines.append("Total,01:00")
        let text = lines.joined(separator: lineEnding) + lineEnding
        return (bom ? self.bom : Data()) + Data(text.utf8)
    }

    // MARK: The export with clock times

    static let timedHeader = "type,start,finish,comment,tags"

    struct TimedRow {
        var type: String
        var start: String
        var finish: String
        var comment: String = ""
    }

    /// `rows` newest first, as aTimeLogger writes them: CRLF, no byte order mark, no summary block.
    static func timedExport(_ rows: [TimedRow], header: String = timedHeader, lineEnding: String = "\r\n") -> Data {
        var lines = [header]
        for r in rows {
            lines.append(CSV.serialize([[r.type, r.start, r.finish, r.comment, ""]]).trimmingCharacters(in: .newlines))
        }
        return Data((lines.joined(separator: lineEnding) + lineEnding).utf8)
    }

    /// The export with clock times aTimeLogger would write for `schedule`: wall-clock times in the
    /// calendar's zone, newest start first, the seconds left off when they are zero.
    static func timedRows(for schedule: Schedule, calendar: Calendar) -> [TimedRow] {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = calendar.timeZone
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        func wallTime(_ seconds: Int) -> String {
            let text = f.string(from: Date(timeIntervalSince1970: TimeInterval(seconds)))
            return text.hasSuffix(":00") ? String(text.dropLast(3)) : text
        }
        return schedule.spans.sorted { $0.start > $1.start }.map {
            TimedRow(type: $0.type, start: wallTime($0.start), finish: wallTime($0.end))
        }
    }

    static func duration(_ seconds: Int) -> String {
        String(format: "%02d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
    }

    static func calendar(_ zone: String) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone)!
        return calendar
    }

    /// A made-up life with real clock times: work blocks with coding inside them, gym sessions,
    /// work running past midnight, the odd multi-day trip, and some zero-length taps.
    struct Schedule {
        struct Span { var type: String; var start: Int; var end: Int }
        var spans: [Span] = []
    }

    static func randomSchedule(days: Int, startingAt firstDay: DateComponents, calendar: Calendar,
                               seed: UInt64) -> Schedule {
        var rng = SplitMix64(seed: seed)
        var schedule = Schedule()
        var dayStart = Int(calendar.date(from: firstDay)!.timeIntervalSince1970)
        var busyUntil: [String: Int] = [:]
        func add(_ type: String, _ start: Int, _ end: Int) {
            precondition(start >= busyUntil[type, default: .min] && end >= start)
            schedule.spans.append(.init(type: type, start: start, end: end))
            busyUntil[type] = end
        }
        for _ in 0..<days {
            let next = Int(calendar.date(byAdding: .day, value: 1, to: Date(timeIntervalSince1970: TimeInterval(dayStart)))!
                .timeIntervalSince1970)
            var t = max(dayStart + Int.random(in: 6 * 3600...10 * 3600, using: &rng), busyUntil["Work", default: 0] + 60)
            for _ in 0..<Int.random(in: 0...3, using: &rng) {
                let length = Int.random(in: 1800...4 * 3600, using: &rng)
                guard t + length < next - 4 * 3600 else { break }
                add("Work", t, t + length)
                var c = t + Int.random(in: 0...900, using: &rng)
                while c + 600 < t + length, Int.random(in: 0...2, using: &rng) > 0 {
                    let cl = Int.random(in: 60...(t + length - c), using: &rng)
                    add("Coding @ Work", c, c + cl)
                    c += cl + Int.random(in: 0...1200, using: &rng)
                }
                if Int.random(in: 0...9, using: &rng) == 0 { add("Work", t + length, t + length) }
                t += length + Int.random(in: 600...7200, using: &rng)
            }
            if Int.random(in: 0...2, using: &rng) == 0, t + 5400 < next - 3600 {
                let g = max(t, busyUntil["Gym", default: 0]) + Int.random(in: 0...3600, using: &rng)
                add("Gym", g, g + Int.random(in: 1800...5400, using: &rng))
            }
            if Int.random(in: 0...6, using: &rng) == 0 {
                // Work late, across midnight, with a little coding on each side of it.
                let s = next - Int.random(in: 1800...7200, using: &rng)
                if s > busyUntil["Work", default: 0], s > busyUntil["Coding @ Work", default: 0] {
                    let e = next + Int.random(in: 600...7200, using: &rng)
                    add("Work", s, e)
                    add("Coding @ Work", s + 60, e - 60)
                }
            }
            if Int.random(in: 0...40, using: &rng) == 0, next > busyUntil["Trip", default: 0] {
                let s = next - Int.random(in: 3600...20_000, using: &rng)
                add("Trip", s, s + Int.random(in: 30 * 3600...44 * 3600, using: &rng))
            }
            dayStart = next
        }
        return schedule
    }

    /// The export aTimeLogger would write for `schedule`: dates only, newest start first.
    static func rows(for schedule: Schedule, calendar: Calendar) -> [Row] {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = calendar.timeZone
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return schedule.spans.sorted { $0.start > $1.start }.map {
            Row(type: $0.type, seconds: $0.end - $0.start,
                from: f.string(from: Date(timeIntervalSince1970: TimeInterval($0.start))),
                to: f.string(from: Date(timeIntervalSince1970: TimeInterval($0.end))))
        }
    }
}

struct SplitMix64: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

extension ATimeLoggerImport {
    /// Whether any two entries of one type overlap by more than an instant.
    var hasSameTypeOverlap: Bool {
        let byType = Dictionary(grouping: entries, by: \.typeName)
        for list in byType.values {
            let sorted = list.sorted { $0.start < $1.start }
            for (a, b) in zip(sorted, sorted.dropFirst()) where b.start < a.end { return true }
        }
        return false
    }

    func entries(of type: String) -> [PlacedEntry] { entries.filter { $0.typeName == type } }

    /// Seconds of `child` entries not covered by any `parent` entry.
    func secondsOutside(child: String, parent: String) -> Int {
        let parents = entries(of: parent).map { ($0.start.timeIntervalSince1970, $0.end.timeIntervalSince1970) }
        var outside = 0.0
        for c in entries(of: child) {
            var covered = 0.0
            for p in parents {
                covered += max(0, min(p.1, c.end.timeIntervalSince1970) - max(p.0, c.start.timeIntervalSince1970))
            }
            outside += c.end.timeIntervalSince(c.start) - covered
        }
        return Int(outside)
    }
}
