import Foundation
import MyTimeCore
import SwiftUI

extension SnapshotCatalog {
    static var importing: [SnapshotScreen] {
        [
            fileScreen("import-atimelogger", fileName: "atimelogger-sample.csv") { _ in Data(syntheticATimeLogger.utf8) },
            fileScreen("import-atimelogger-done", fileName: "atimelogger-sample.csv") { context in
                // The same file imported once already.
                let data = Data(syntheticATimeLogger.utf8)
                let parsed = try ATimeLoggerImporter.parse(data, fileName: "atimelogger-sample.csv",
                                                           calendar: context.model.calendar)
                _ = try await context.store.applyATimeLoggerImport(parsed, parents: [:], at: context.model.now())
                return data
            },
            fileScreen("import-atimelogger-many-types", fileName: "atimelogger-long.csv") { _ in
                // Enough types that the list scrolls.
                let names = ["Work", "Sleep", "Commute", "Cooking", "Reading", "Gym", "Errands", "Email @ Work",
                             "Meetings @ Work", "Walk", "Shopping", "Cleaning", "Calls", "Piano"]
                var lines = ["Activity type,Duration,From,To,Comment,Tags"]
                for day in stride(from: 28, through: 1, by: -1) {
                    for (index, name) in names.enumerated() where (day + index) % 3 != 0 {
                        lines.append("\(name),00:\(10 + index * 3):00,2024-03-\(day < 10 ? "0" : "")\(day),2024-03-\(day < 10 ? "0" : "")\(day),,")
                    }
                }
                return Data((lines.joined(separator: "\n") + "\n").utf8)
            },
            fileScreen("import-mytime-csv", fileName: "mytime.csv") { context in
                try await syntheticMyTimeCSV(context)
            },
            fileScreen("import-errors", fileName: "mytime-edited.csv") { _ in Data(syntheticBrokenCSV.utf8) },
            fileScreen("import-unknown", fileName: "bank-statement.csv") { _ in
                Data("Date,Description,Amount\n2026-12-01,Coffee,-3.50\n2026-12-02,Salary,2500.00\n".utf8)
            },
        ]
    }

    /// A screen for the sheet on a file written into the scratch folder by `contents`.
    private static func fileScreen(_ name: String, fileName: String,
                                   contents: @escaping @MainActor (SnapshotContext) async throws -> Data) -> SnapshotScreen {
        SnapshotScreen(name, prepare: { context in
            try await contents(context).write(to: context.scratch.appendingPathComponent(fileName))
        }) { context in
            context.wrap(ImportSheet(file: Navigation.ImportFile(url: context.scratch.appendingPathComponent(fileName))))
        }
    }

    /// Made up, in aTimeLogger's export layout: newest first, then its summary block. "Work" exists
    /// in the sample data; the rest would be created.
    private static let syntheticATimeLogger = """
        Activity type,Duration,From,To,Comment,Tags
        Work,08:00:00,2024-02-14,2024-02-14,,
        Code review @ Work,01:30:00,2024-02-14,2024-02-14,,
        Reading,00:45:00,2024-02-13,2024-02-13,,
        Work,07:30:00,2024-02-13,2024-02-13,,
        Sport,01:30:00,2024-01-20,2024-01-20,,
        Running @ Sport,00:50:00,2024-01-20,2024-01-20,,
        Reading,01:10:00,2024-01-05,2024-01-05,"Long chapter, good one",
        Work,06:00:00,2023-12-12,2023-12-12,,
        Code review @ Work,00:40:00,2023-12-12,2023-12-12,,
        Sport,01:00:00,2023-11-28,2023-11-28,,
        Running @ Sport,00:35:00,2023-11-28,2023-11-28,,
        Work,08:15:00,2023-11-03,2023-11-03,,
        ,
        Activity type,Duration,Percent
        Work,29:45:00,77.00%
        Total,38:35

        """

    /// The sample database exported, then edited: one comment changed and two entries added on
    /// types that do not exist yet.
    @MainActor
    private static func syntheticMyTimeCSV(_ context: SnapshotContext) async throws -> Data {
        var entries = try await context.store.allEntries().sorted { $0.start < $1.start }
        var types = try await context.store.allTypes()
        if !entries.isEmpty { entries[0].comment = "Edited in a spreadsheet" }
        let music = ActivityType(name: "Music", colorHex: "#7A4FC4")
        let piano = ActivityType(name: "Piano", parentID: music.id, colorHex: "#B8336A")
        let reading = ActivityType(name: "Reading", colorHex: "#5E6B1F")
        types += [music, piano, reading]
        let now = context.model.now()
        for (type, hoursAgo) in [(piano, 30.0), (reading, 50.0), (reading, 74.0)] {
            let start = now.addingTimeInterval(-hoursAgo * 3600)
            entries.append(Entry(typeID: type.id, start: start, end: start.addingTimeInterval(2700)))
        }
        return Data(MyTimeCSV.encode(entries: entries, types: types, timeZone: context.model.calendar.timeZone,
                                     now: now).utf8)
    }

    private static let syntheticBrokenCSV = """
        id,type,parent,start,end,duration,comment,approximate
        6A1F0C2E-4B7D-4E59-9C0B-2D3E4F5A6B7C,Work,,2026-12-01T09:00:00+01:00,2026-12-01T12:00:00+01:00,3:00:00,,false
        not-an-id,Work,,2026-12-02T09:00:00+01:00,2026-12-02T12:00:00+01:00,3:00:00,,false
        ,,,2026-12-03T09:00:00+01:00,2026-12-03T10:00:00+01:00,1:00:00,,false
        ,Work,,2026-12-04 nine o'clock,2026-12-04T12:00:00+01:00,3:00:00,,false
        ,Work,,2026-12-05T12:00:00+01:00,2026-12-05T09:00:00+01:00,-3:00:00,,false
        ,Work,,2026-12-06T09:00:00+01:00
        6A1F0C2E-4B7D-4E59-9C0B-2D3E4F5A6B7C,Work,,2026-12-07T09:00:00+01:00,2026-12-07T10:00:00+01:00,1:00:00,,maybe

        """
}
