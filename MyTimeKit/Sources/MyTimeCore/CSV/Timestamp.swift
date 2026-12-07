import Foundation

/// ISO 8601 timestamps with a numeric offset, to the second, done with integer arithmetic so that
/// writing and reading never depend on the locale or on formatter caching.
enum Timestamp {
    /// `2026-12-06T09:02:00-05:00`, using `timeZone`'s offset at that instant.
    static func format(_ date: Date, timeZone: TimeZone) -> String {
        let seconds = Int(date.timeIntervalSince1970.rounded(.down))
        // Historical zones can have offsets with seconds (local mean time). The written offset is
        // rounded to whole minutes and the wall time computed from that same offset, so the string
        // always names exactly `date`.
        let rawOffset = timeZone.secondsFromGMT(for: date)
        let offsetMinutes = Int((Double(rawOffset) / 60).rounded())
        let local = seconds + offsetMinutes * 60
        let (days, secondOfDay) = local.floorDivided(by: 86_400)
        let (y, m, d) = civil(fromDays: days)
        let sign = offsetMinutes < 0 ? "-" : "+"
        let absOffset = abs(offsetMinutes)
        return "\(pad(y, 4))-\(pad(m, 2))-\(pad(d, 2))T\(pad(secondOfDay / 3600, 2)):\(pad(secondOfDay / 60 % 60, 2))"
            + ":\(pad(secondOfDay % 60, 2))\(sign)\(pad(absOffset / 60, 2)):\(pad(absOffset % 60, 2))"
    }

    /// Accepts `YYYY-MM-DDTHH:MM:SS` (a space may replace `T`, fractional seconds are dropped)
    /// followed by `Z` or an offset written `±HH:MM`, `±HHMM` or `±HH`. Nil for anything else,
    /// including impossible dates such as February 30.
    static func parse(_ text: String) -> Date? {
        let b = Array(text.utf8)
        guard b.count >= 20 else { return nil }
        guard let year = digits(b, 0, 4), b[4] == dash, let month = digits(b, 5, 2), b[7] == dash,
              let day = digits(b, 8, 2), b[10] == UInt8(ascii: "T") || b[10] == UInt8(ascii: " "),
              let hour = digits(b, 11, 2), b[13] == colon, let minute = digits(b, 14, 2), b[16] == colon,
              let second = digits(b, 17, 2)
        else { return nil }
        guard (1...12).contains(month), (1...daysInMonth(year: year, month: month)).contains(day),
              hour < 24, minute < 60, second < 60
        else { return nil }

        var i = 19
        if b[i] == UInt8(ascii: ".") {
            i += 1
            let fractionStart = i
            while i < b.count, isDigit(b[i]) { i += 1 }
            guard i > fractionStart else { return nil }
        }
        guard i < b.count else { return nil }
        let offsetSeconds: Int
        switch b[i] {
        case UInt8(ascii: "Z"), UInt8(ascii: "z"):
            guard i + 1 == b.count else { return nil }
            offsetSeconds = 0
        case UInt8(ascii: "+"), dash:
            let sign = b[i] == dash ? -1 : 1
            let rest = b.count - (i + 1)
            guard let oh = digits(b, i + 1, 2) else { return nil }
            var om = 0
            switch rest {
            case 2: break
            case 4: guard let v = digits(b, i + 3, 2) else { return nil }; om = v
            case 5: guard b[i + 3] == colon, let v = digits(b, i + 4, 2) else { return nil }; om = v
            default: return nil
            }
            guard oh < 24, om < 60 else { return nil }
            offsetSeconds = sign * (oh * 3600 + om * 60)
        default:
            return nil
        }
        let local = days(fromCivil: year, month, day) * 86_400 + hour * 3600 + minute * 60 + second
        return Date(timeIntervalSince1970: TimeInterval(local - offsetSeconds))
    }

    /// `H:MM:SS`, hours unpadded and unbounded.
    static func clock(_ seconds: Int) -> String {
        let s = max(0, seconds)
        return "\(s / 3600):\(pad(s / 60 % 60, 2)):\(pad(s % 60, 2))"
    }

    /// Reads what `clock` writes: `H:MM:SS` with one or more hour digits. Nil for anything else.
    static func parseClock(_ text: String) -> Int? {
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 3, (1...9).contains(parts[0].utf8.count), parts[1].utf8.count == 2,
              parts[2].utf8.count == 2, parts.allSatisfy({ $0.utf8.allSatisfy(isDigit) }),
              let h = Int(parts[0]), let m = Int(parts[1]), let s = Int(parts[2]), m < 60, s < 60
        else { return nil }
        return h * 3600 + m * 60 + s
    }

    // MARK: Civil calendar (proleptic Gregorian), after Howard Hinnant's days_from_civil.

    static func days(fromCivil year: Int, _ month: Int, _ day: Int) -> Int {
        let y = month <= 2 ? year - 1 : year
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let mp = (month + 9) % 12
        let doy = (153 * mp + 2) / 5 + day - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146_097 + doe - 719_468
    }

    static func civil(fromDays z0: Int) -> (year: Int, month: Int, day: Int) {
        let z = z0 + 719_468
        let era = (z >= 0 ? z : z - 146_096) / 146_097
        let doe = z - era * 146_097
        let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146_096) / 365
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let d = doy - (153 * mp + 2) / 5 + 1
        let m = mp < 10 ? mp + 3 : mp - 9
        return (yoe + era * 400 + (m <= 2 ? 1 : 0), m, d)
    }

    static func daysInMonth(year: Int, month: Int) -> Int {
        switch month {
        case 2: (year % 4 == 0 && year % 100 != 0) || year % 400 == 0 ? 29 : 28
        case 4, 6, 9, 11: 30
        default: 31
        }
    }

    /// The decimal value of `count` ASCII digits starting at `start`, or nil.
    static func digits(_ b: [UInt8], _ start: Int, _ count: Int) -> Int? {
        guard start >= 0, start + count <= b.count else { return nil }
        var value = 0
        for i in start..<(start + count) {
            guard isDigit(b[i]) else { return nil }
            value = value * 10 + Int(b[i] - UInt8(ascii: "0"))
        }
        return value
    }

    static func isDigit(_ byte: UInt8) -> Bool { byte >= UInt8(ascii: "0") && byte <= UInt8(ascii: "9") }

    private static let dash = UInt8(ascii: "-")
    private static let colon = UInt8(ascii: ":")

    private static func pad(_ value: Int, _ width: Int) -> String {
        let s = String(value)
        return s.count >= width ? s : String(repeating: "0", count: width - s.count) + s
    }
}

extension Int {
    /// Quotient and remainder rounding toward negative infinity, so times before 1970 work.
    func floorDivided(by divisor: Int) -> (quotient: Int, remainder: Int) {
        let q = self / divisor, r = self % divisor
        return r < 0 ? (q - 1, r + divisor) : (q, r)
    }
}
