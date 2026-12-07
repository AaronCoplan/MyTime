import Foundation

/// Gives clock times to entries that only have a From date, a To date and a duration.
///
/// Priorities, highest first:
/// 1. Entries of one type never overlap, so per-type totals survive union maths exactly.
/// 2. An entry starts on its From day and ends on its To day.
/// 3. Start order across types follows the input order. That is what keeps a child type's time
///    inside its parent's, so it is only relaxed, one edge at a time, where it makes (2) impossible.
///
/// All arithmetic is in whole unix seconds; day boundaries come from a calendar, so days of 23 and
/// 25 hours are handled.
struct ATimeLoggerLayout {
    struct Item: Hashable, Sendable {
        var typeIndex: Int
        var duration: Int
        /// Days since 1970-01-01 in the proleptic Gregorian calendar.
        var fromDay: Int
        var toDay: Int
    }

    struct Result: Hashable, Sendable {
        /// Unix seconds, one per item, in item order.
        var starts: [Int]
        /// Items placed outside their From/To dates.
        var mismatched: [Bool]
        /// Order edges dropped to make the layout fit the dates.
        var relaxedEdges: Int
        var dateMismatchCount: Int { mismatched.count { $0 } }
    }

    /// `items` must be in chronological order: by From day, and within a day in start order.
    static func layout(_ items: [Item], clock: inout DayClock, anchorHour: Int) -> Result {
        let n = items.count
        guard n > 0 else { return Result(starts: [], mismatched: [], relaxedEdges: 0) }

        // Date bounds on the start. The end must fall after midnight of the To day when the entry
        // crosses midnight, and no later than the last second of the To day.
        var lower = [Int](repeating: 0, count: n)
        var upper = [Int](repeating: 0, count: n)
        for (i, item) in items.enumerated() {
            let fromStart = clock.start(of: item.fromDay)
            var lo = fromStart
            if item.toDay > item.fromDay { lo = max(lo, clock.start(of: item.toDay) + 1 - item.duration) }
            lower[i] = lo
            upper[i] = min(clock.start(of: item.fromDay + 1) - 1, clock.start(of: item.toDay + 1) - 1 - item.duration)
        }

        var nextSame = [Int?](repeating: nil, count: n)
        var prevSame = [Int?](repeating: nil, count: n)
        var lastOfType: [Int: Int] = [:]
        for i in 0..<n {
            if let p = lastOfType[items[i].typeIndex] {
                nextSame[p] = i
                prevSame[i] = p
            }
            lastOfType[items[i].typeIndex] = i
        }

        // The order constraint starts as a chain and becomes a DAG as edges are relaxed: dropping
        // n -> g adds p -> g for each predecessor p of n, so g still follows everything n followed.
        // An edge once dropped is never added back, so relaxation terminates.
        var orderNext: [[Int]] = (0..<n).map { $0 + 1 < n ? [$0 + 1] : [] }
        var orderPrev: [[Int]] = (0..<n).map { $0 > 0 ? [$0 - 1] : [] }
        // Dropped predecessors are still preferred, just not required.
        var softPrev: [[Int]] = Array(repeating: [], count: n)
        var dropped: Set<Edge> = []

        enum Via { case bound, same(Int), order(Int) }
        var latest = [Int](repeating: 0, count: n)
        var via = [Via](repeating: .bound, count: n)

        func backwardPass(useOrder: Bool) {
            for i in stride(from: n - 1, through: 0, by: -1) {
                var value = upper[i]
                var reason = Via.bound
                if let j = nextSame[i], latest[j] - items[i].duration < value {
                    value = latest[j] - items[i].duration
                    reason = .same(j)
                }
                if useOrder {
                    for j in orderNext[i] where latest[j] < value {
                        value = latest[j]
                        reason = .order(j)
                    }
                }
                latest[i] = value
                via[i] = reason
            }
        }

        // Entries that miss their dates even with no order at all cannot be helped by relaxing it.
        backwardPass(useOrder: false)
        let fixable = (0..<n).map { lower[$0] <= latest[$0] }

        // Each round relaxes, for every fixable entry that cannot reach its dates, the first order
        // edge on the chain of constraints that pins it.
        backwardPass(useOrder: true)
        while true {
            var toDrop: Set<Edge> = []
            for i in 0..<n where lower[i] > latest[i] && fixable[i] {
                var node = i
                walk: while true {
                    switch via[node] {
                    case .bound: break walk
                    case let .same(j): node = j
                    case let .order(j): toDrop.insert(Edge(from: node, to: j)); break walk
                    }
                }
            }
            if toDrop.isEmpty { break }
            for edge in toDrop.sorted() {
                guard let k = orderNext[edge.from].firstIndex(of: edge.to) else { continue }
                orderNext[edge.from].remove(at: k)
                orderPrev[edge.to].removeAll { $0 == edge.from }
                softPrev[edge.to].append(edge.from)
                dropped.insert(edge)
                for p in orderPrev[edge.from]
                where !orderNext[p].contains(edge.to) && !dropped.contains(Edge(from: p, to: edge.to)) {
                    orderNext[p].append(edge.to)
                    orderPrev[edge.to].append(p)
                }
            }
            backwardPass(useOrder: true)
        }

        // Forward pass: the first entry of each day prefers the anchor hour, every other entry
        // packs as early as its constraints allow. Never later than `latest`, which keeps every
        // later entry placeable; never earlier than `floor`, which protects priority (1) even for
        // an entry that cannot meet its dates.
        var starts = [Int](repeating: 0, count: n)
        var mismatched = [Bool](repeating: false, count: n)
        for i in 0..<n {
            let item = items[i]
            var floor = lower[i]
            if let p = prevSame[i] { floor = max(floor, starts[p] + items[p].duration) }
            var want = floor
            // An order predecessor that missed its dates sits past its own `latest`; following it
            // would push this entry off its dates too, so it is only a preference here.
            for p in orderPrev[i] {
                floor = max(floor, min(starts[p], latest[p]))
                want = max(want, starts[p])
            }
            want = max(want, floor)
            if i == 0 || items[i - 1].fromDay != item.fromDay {
                want = max(want, clock.anchor(of: item.fromDay, hour: anchorHour))
            }
            for p in softPrev[i] { want = max(want, starts[p]) }
            let start = max(floor, min(want, latest[i]))
            starts[i] = start
            mismatched[i] = start < lower[i] || start > upper[i]
        }
        return Result(starts: starts, mismatched: mismatched, relaxedEdges: dropped.count)
    }
}

private struct Edge: Hashable, Comparable {
    var from: Int
    var to: Int
    static func < (a: Edge, b: Edge) -> Bool { (a.from, a.to) < (b.from, b.to) }
}

/// Start-of-day and anchor times for Gregorian day numbers in one time zone, cached because the
/// layout asks for the same few days many times.
struct DayClock {
    private let calendar: Calendar
    private var starts: [Int: Int] = [:]

    /// File dates are Gregorian whatever calendar the person uses, so only the time zone is taken.
    init(timeZone: TimeZone) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        self.calendar = calendar
    }

    mutating func start(of day: Int) -> Int {
        if let cached = starts[day] { return cached }
        let (y, m, d) = Timestamp.civil(fromDays: day)
        // Noon exists on every day, unlike midnight in zones that change their clocks at 00:00.
        let noon = calendar.date(from: DateComponents(year: y, month: m, day: d, hour: 12))
        let value = noon.map { Int(calendar.startOfDay(for: $0).timeIntervalSince1970.rounded(.down)) }
            ?? day * 86_400
        starts[day] = value
        return value
    }

    /// `hour`:00 on the wall clock of that day, or the first moment after it if the clock skips it.
    mutating func anchor(of day: Int, hour: Int) -> Int {
        let dayStart = start(of: day)
        let date = calendar.date(bySettingHour: hour, minute: 0, second: 0,
                                 of: Date(timeIntervalSince1970: TimeInterval(dayStart)))
        let value = date.map { Int($0.timeIntervalSince1970.rounded(.down)) } ?? dayStart + hour * 3600
        return min(max(value, dayStart), start(of: day + 1) - 1)
    }
}
