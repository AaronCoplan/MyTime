import Foundation
import MyTimeCore

/// Made-up data for development: the screenshot tool and `-MyTimeSeedSampleData YES`, which the
/// app honors only together with `-MyTimeProfile`. It mirrors what the design mockups show.
public enum SampleData {
    /// Sunday 6 December 2026 at 3:14:40 PM in the calendar's time zone.
    public static func referenceNow(calendar: Calendar) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: 6, hour: 15, minute: 14, second: 40)) ?? Date()
    }

    public static func seedIfEmpty(_ store: Store, calendar: Calendar, now: Date) async throws {
        guard try await store.allTypes().isEmpty else { return }
        try await seed(store, calendar: calendar, now: now)
    }

    public static func seed(_ store: Store, calendar: Calendar, now: Date) async throws {
        let work = try await store.createType(name: "Work", parentID: nil, colorHex: "#2456C2")
        let coding = try await store.createType(name: "Coding @ Work", parentID: work.id, colorHex: "#E8892A")
        let inHouse = try await store.createType(name: "In House", parentID: nil, colorHex: "#0F8F84")

        // Earlier days first, so entries are created roughly in the order they would have happened.
        let today = calendar.startOfDay(for: now)
        var random = Generator(seed: 0x4D79_5469)
        for daysAgo in stride(from: 24, through: 1, by: -1) {
            guard let day = calendar.date(byAdding: .day, value: -daysAgo, to: today) else { continue }
            let weekday = calendar.component(.weekday, from: day)
            if weekday == 1 || weekday == 7 {
                if daysAgo % 3 == 0 {
                    try await add(store, inHouse.id, day, calendar, from: (10, 15 + random.next(30)), minutes: 45 + random.next(60))
                }
                continue
            }
            let morningStart = (8, 50 + random.next(25))
            let morning = 190 + random.next(40)
            let afternoonStart = (13, 5 + random.next(30))
            let afternoon = 230 + random.next(60)
            try await add(store, work.id, day, calendar, from: morningStart, minutes: morning)
            try await add(store, work.id, day, calendar, from: afternoonStart, minutes: afternoon)
            try await add(store, coding.id, day, calendar, from: (9, 30 + random.next(20)), minutes: 60 + random.next(70))
            try await add(store, coding.id, day, calendar, from: (13, 40 + random.next(15)), minutes: 80 + random.next(90))
            if daysAgo % 4 == 0 {
                try await add(store, inHouse.id, day, calendar, from: (18, 30 + random.next(20)), minutes: 40 + random.next(50),
                              comment: "Laundry, dishes")
            }
        }

        // Today, as the mockups draw it: Work since 9:02 with three finished coding stretches and one running.
        let workStart = now.addingTimeInterval(-(6 * 3600 + 12 * 60 + 40))
        for (from, to) in [(28, 103), (123, 198), (248, 283)] {
            _ = try await store.createEntry(typeID: coding.id, start: workStart.addingTimeInterval(Double(from * 60)),
                                            end: workStart.addingTimeInterval(Double(to * 60)), comment: "")
        }
        try await store.startTimer(typeID: work.id, at: workStart, exclusive: false)
        try await store.startTimer(typeID: coding.id, at: now.addingTimeInterval(-(42 * 60 + 10)), exclusive: false)

        // One imported day, so screens that mark approximate entries have something to show.
        if let imported = calendar.date(from: DateComponents(year: 2024, month: 11, day: 13, hour: 9)) {
            let firstEnd = imported.addingTimeInterval(4 * 3600 + 16 * 60 + 24)
            let entries = [
                ATimeLoggerImport.PlacedEntry(typeName: "Work", start: imported, end: firstEnd, comment: ""),
                ATimeLoggerImport.PlacedEntry(typeName: "Work", start: firstEnd, end: firstEnd.addingTimeInterval(28 * 60 + 39), comment: ""),
            ]
            let sample = ATimeLoggerImport(
                fileName: "report-sample.csv", fileSHA256: "sample-data", lineCount: 11,
                types: [.init(name: "Work", entryCount: 2, totalSeconds: 17_103, suggestedParentName: nil)],
                entries: entries, firstDay: calendar.startOfDay(for: imported), lastDay: calendar.startOfDay(for: imported),
                crossMidnightCount: 0, dateMismatchCount: 0)
            _ = try await store.applyATimeLoggerImport(sample, parents: [:], at: now)
        }
    }

    private static func add(_ store: Store, _ typeID: UUID, _ day: Date, _ calendar: Calendar,
                            from: (hour: Int, minute: Int), minutes: Int, comment: String = "") async throws {
        guard let start = calendar.date(byAdding: .minute, value: from.hour * 60 + from.minute, to: day) else { return }
        _ = try await store.createEntry(typeID: typeID, start: start,
                                        end: start.addingTimeInterval(Double(minutes * 60)), comment: comment)
    }

    /// A small fixed-seed generator so the sample data is the same on every run.
    private struct Generator {
        private var state: UInt64

        init(seed: UInt64) { state = seed }

        mutating func next(_ upperBound: Int) -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((state >> 33) % UInt64(max(1, upperBound)))
        }
    }
}
