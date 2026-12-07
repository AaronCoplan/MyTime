/// Durations as text. Parts are always rounded down, so a display never shows a minute that has
/// not fully elapsed. Hours never roll over into days. Negative input is treated as zero.
public enum DurationFormat {
    /// "6:12:40": hours unpadded, then minutes and seconds.
    public static func clock(_ seconds: Int) -> String {
        let (h, m, s) = parts(seconds)
        return "\(h):\(twoDigits(m)):\(twoDigits(s))"
    }

    /// "6h 12m", "8h 06m", "47m", and "—" under one minute. Minutes are padded once there are
    /// hours, so a column of totals lines up.
    public static func hoursMinutes(_ seconds: Int) -> String {
        let (h, m, _) = parts(seconds)
        if h > 0 { return "\(h)h \(twoDigits(m))m" }
        if m > 0 { return "\(m)m" }
        return "—"
    }

    /// "6:12": hours unpadded, then minutes.
    public static func menuBar(_ seconds: Int) -> String {
        let (h, m, _) = parts(seconds)
        return "\(h):\(twoDigits(m))"
    }

    private static func parts(_ seconds: Int) -> (hours: Int, minutes: Int, seconds: Int) {
        let total = max(0, seconds)
        return (total / 3600, total % 3600 / 60, total % 60)
    }

    private static func twoDigits(_ value: Int) -> String {
        value < 10 ? "0\(value)" : "\(value)"
    }
}
