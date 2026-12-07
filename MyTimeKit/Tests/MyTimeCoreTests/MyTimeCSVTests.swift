import Foundation
import Testing
@testable import MyTimeCore

@Suite struct MyTimeCSVTests {
    let newYork = TimeZone(identifier: "America/New_York")!
    let work = ActivityType(name: "Work", colorHex: "#2456C2")
    var coding: ActivityType { ActivityType(name: "Coding, deep", parentID: work.id, colorHex: "#E8892A") }

    func date(_ iso: String) -> Date { Timestamp.parse(iso)! }

    let header = "id,type,parent,start,end,duration,comment,approximate"

    @Test func encodesOldestFirstWithOffsetsAndDurations() {
        let coding = coding
        let a = Entry(id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!, typeID: work.id,
                      start: date("2026-12-06T09:02:00-05:00"), end: date("2026-12-06T10:30:05-05:00"))
        let b = Entry(id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, typeID: coding.id,
                      start: date("2026-12-06T08:00:00-05:00"), end: nil, comment: "x", approximate: true)
        let text = MyTimeCSV.encode(entries: [a, b], types: [work, coding], timeZone: newYork,
                                    now: date("2026-12-06T11:00:00-05:00"))
        #expect(text == """
            \(header)
            00000000-0000-0000-0000-000000000001,"Coding, deep",Work,2026-12-06T08:00:00-05:00,,3:00:00,x,true
            00000000-0000-0000-0000-000000000002,Work,,2026-12-06T09:02:00-05:00,2026-12-06T10:30:05-05:00,1:28:05,,false

            """)
    }

    @Test func writesNumericOffsetForUTC() {
        let e = Entry(typeID: work.id, start: Date(timeIntervalSince1970: 0), end: Date(timeIntervalSince1970: 360_000))
        let text = MyTimeCSV.encode(entries: [e], types: [work], timeZone: .gmt, now: .now)
        #expect(text.contains(",1970-01-01T00:00:00+00:00,1970-01-05T04:00:00+00:00,100:00:00,"))
    }

    @Test func roundTripsAcrossDaylightSavingWithRunningEntryAndAwkwardComment() throws {
        let coding = coding
        // 2026-03-08 is the spring-forward day in New York; 2026-11-01 the fall-back day.
        let entries = [
            Entry(typeID: work.id, start: date("2026-03-08T01:30:00-05:00"), end: date("2026-03-08T03:30:00-04:00"),
                  comment: "a, \"quoted\"\nsecond line", approximate: true),
            Entry(typeID: coding.id, start: date("2026-11-01T01:30:00-04:00"), end: date("2026-11-01T01:30:00-05:00"),
                  comment: "  spaces kept  "),
            Entry(typeID: work.id, start: date("2026-12-06T09:00:00-05:00"), end: nil),
        ]
        let text = MyTimeCSV.encode(entries: entries, types: [work, coding], timeZone: newYork, now: .now)
        #expect(text.contains("2026-03-08T01:30:00-05:00,2026-03-08T03:30:00-04:00,1:00:00,"))
        #expect(text.contains("2026-11-01T01:30:00-04:00,2026-11-01T01:30:00-05:00,1:00:00,"))

        let rows = try MyTimeCSV.decode(Data(text.utf8))
        #expect(rows.count == 3)
        for (row, entry) in zip(rows, entries) {
            #expect(row.id == entry.id)
            #expect(row.start == entry.start)
            #expect(row.end == entry.end)
            #expect(row.comment == entry.comment)
            #expect(row.approximate == entry.approximate)
        }
        #expect(rows.map(\.typeName) == ["Work", "Coding, deep", "Work"])
        #expect(rows.map(\.parentName) == [nil, "Work", nil])
        #expect(rows.map(\.line) == [2, 4, 5])
        // Only the running row carries its duration: how long it had run when written.
        #expect(rows[0].durationSeconds == nil && rows[1].durationSeconds == nil)
        #expect(rows[2].durationSeconds != nil)
    }

    @Test func roundTripIsExactInManyZones() throws {
        var entries: [Entry] = []
        var t = 1_500_000_000
        for i in 0..<200 {
            t += 7_919 * (i % 13 + 1)
            entries.append(Entry(typeID: work.id, start: Date(timeIntervalSince1970: TimeInterval(t)),
                                 end: Date(timeIntervalSince1970: TimeInterval(t + i * 61))))
        }
        for zone in ["UTC", "Asia/Kolkata", "Australia/Lord_Howe", "America/St_Johns", "Pacific/Chatham"] {
            let text = MyTimeCSV.encode(entries: entries, types: [work], timeZone: TimeZone(identifier: zone)!, now: .now)
            let rows = try MyTimeCSV.decode(Data(text.utf8))
            #expect(rows.map(\.start) == entries.map(\.start))
            #expect(rows.map(\.end) == entries.map(\.end))
        }
    }

    @Test func historicalOffsetWithSecondsStillNamesTheSameInstant() throws {
        // New York used local mean time, -04:56:02, before 1883.
        let e = Entry(typeID: work.id, start: Date(timeIntervalSince1970: -3_000_000_000),
                      end: Date(timeIntervalSince1970: -2_999_999_000))
        let rows = try MyTimeCSV.decode(Data(MyTimeCSV.encode(entries: [e], types: [work], timeZone: newYork, now: .now).utf8))
        #expect(rows.first?.start == e.start)
        #expect(rows.first?.end == e.end)
    }

    @Test func decodeAcceptsBOMBlankIDAndOtherOffsetForms() throws {
        let text = """
            \(header)
            ,Read,,2026-01-02T03:04:05Z,2026-01-02T04:04:05+0100,,,
            ,Read,,2026-01-02 03:04:05.75+01,,12:00:00,,TRUE

            """
        let rows = try MyTimeCSV.decode(Data([0xEF, 0xBB, 0xBF]) + Data(text.utf8))
        #expect(rows.count == 2)
        #expect(rows[0].id == nil)
        #expect(rows[0].end == rows[0].start)
        #expect(rows[0].approximate == false)
        #expect(rows[1].start == date("2026-01-02T02:04:05Z"))
        #expect(rows[1].end == nil)
        #expect(rows[1].durationSeconds == 12 * 3600)
        #expect(rows[0].durationSeconds == nil)
        #expect(rows[1].approximate == true)
    }

    @Test func decodeRejectsWrongHeader() {
        #expect(throws: MyTimeCSVError(issues: [.init(line: 1, kind: .wrongHeader)])) {
            try MyTimeCSV.decode(Data("id,type\n".utf8))
        }
        #expect(throws: MyTimeCSVError(issues: [.init(line: 1, kind: .wrongHeader)])) {
            try MyTimeCSV.decode(Data())
        }
        #expect(throws: MyTimeCSVError(issues: [.init(line: 1, kind: .notUTF8)])) {
            try MyTimeCSV.decode(Data([0xC3, 0x28]))
        }
    }

    @Test func decodeCollectsEveryProblemWithItsLine() {
        let id = "6F9619FF-8B86-D011-B42D-00C04FC964FF"
        let text = """
            \(header)
            \(id),Work,,2026-01-01T09:00:00Z,2026-01-01T10:00:00Z,,,false
            not-a-uuid,Work,,2026-01-01T09:00:00Z,,0:00:01,,false
            \(id.lowercased()),Work,,2026-01-01T09:00:00Z,,0:00:01,,false
            ,  ,,2026-01-01T09:00:00Z,,0:00:01,,false
            ,Work,,2026-02-30T09:00:00Z,,0:00:01,,false
            ,Work,,2026-01-01T09:00:00Z,yesterday,,,false
            ,Work,,2026-01-01T09:00:00Z,2026-01-01T08:59:59Z,,,false
            ,Work,,2026-01-01T09:00:00Z,,0:00:01,,maybe
            ,Work,too,few
            ,Work,,2026-01-01T09:00:00,,0:00:01,"multi
            line",false
            ,Work,,2026-01-01T09:00:00Z,,0:00:01,,false,extra
            ,Work,,2026-01-01T09:00:00Z,,1:0:00,,false
            ,Work,,2026-01-01T09:00:00Z,,,,false

            """
        do {
            _ = try MyTimeCSV.decode(Data(text.utf8))
            Issue.record("expected an error")
        } catch let error as MyTimeCSVError {
            let expected: [MyTimeCSVError.Issue] = [
                .init(line: 3, kind: .badID("not-a-uuid")),
                .init(line: 4, kind: .duplicateID(firstLine: 2)),
                .init(line: 5, kind: .emptyTypeName),
                .init(line: 6, kind: .badTimestamp(column: "start", value: "2026-02-30T09:00:00Z")),
                .init(line: 7, kind: .badTimestamp(column: "end", value: "yesterday")),
                .init(line: 8, kind: .endBeforeStart),
                .init(line: 9, kind: .badApproximate("maybe")),
                .init(line: 10, kind: .wrongColumnCount(expected: 8, found: 4)),
                .init(line: 11, kind: .badTimestamp(column: "start", value: "2026-01-01T09:00:00")),
                .init(line: 13, kind: .wrongColumnCount(expected: 8, found: 9)),
                .init(line: 14, kind: .badDuration("1:0:00")),
                .init(line: 15, kind: .badDuration("")),
            ]
            #expect(error.issues == expected)
            #expect(error.description.hasPrefix("Line 3: invalid id"))
        } catch {
            Issue.record("unexpected error \(error)")
        }
    }

    @Test func decodeReportsUnterminatedQuote() {
        #expect(throws: MyTimeCSVError(issues: [.init(line: 2, kind: .malformedCSV(.unterminatedQuote))])) {
            try MyTimeCSV.decode(Data("\(header)\n,Work,,2026-01-01T09:00:00Z,,,\"open,false\n".utf8))
        }
    }

    @Test func timestampParserRejectsMalformedInput() {
        for bad in ["", "2026-01-01", "2026-13-01T00:00:00Z", "2026-01-01T24:00:00Z", "2026-01-01T00:60:00Z",
                    "2026-01-01T00:00:60Z", "2026-01-01T00:00:00+2400", "2026-01-01T00:00:00+01:0",
                    "2026-01-01T00:00:00Zjunk", "2026-01-01T00:00:00.Z", "2026/01/01T00:00:00Z", "2025-02-29T00:00:00Z"] {
            #expect(Timestamp.parse(bad) == nil, "\(bad)")
        }
        #expect(Timestamp.parse("2024-02-29T00:00:00Z") != nil)
    }

    @Test func randomFilesRoundTripEveryField() throws {
        var rng = SplitMix64(seed: 3)
        let pieces = ["a", ",", "\"", "\n", "\r", "\r\n", " ", "é", "😀", "\u{FEFF}", "\t", "\0", "\"\""]
        let zones = ["UTC", "America/New_York", "Australia/Lord_Howe", "Asia/Kathmandu", "Pacific/Chatham", "Europe/London"]
        let parent = ActivityType(name: "Work, \"inc\"", colorHex: "#000000")
        let child = ActivityType(name: "Coding\nnight", parentID: parent.id, colorHex: "#000000")
        let now = Date(timeIntervalSince1970: 2_100_000_000)
        for _ in 0..<300 {
            var entries: [Entry] = []
            for _ in 0..<5 {
                let comment = (0..<Int.random(in: 0...6, using: &rng)).map { _ in pieces.randomElement(using: &rng)! }.joined()
                let start = Date(timeIntervalSince1970: TimeInterval(Int.random(in: 0...2_000_000_000, using: &rng)))
                let end: Date? = Bool.random(using: &rng)
                    ? nil : start.addingTimeInterval(TimeInterval(Int.random(in: 0...200_000, using: &rng)))
                entries.append(Entry(typeID: Bool.random(using: &rng) ? parent.id : child.id, start: start, end: end,
                                     comment: comment, approximate: Bool.random(using: &rng)))
            }
            let zone = TimeZone(identifier: zones.randomElement(using: &rng)!)!
            let rows = try MyTimeCSV.decode(Data(MyTimeCSV.encode(entries: entries, types: [parent, child],
                                                                  timeZone: zone, now: now).utf8))
            let sorted = entries.sorted { ($0.start, $0.id.uuidString) < ($1.start, $1.id.uuidString) }
            #expect(rows.count == sorted.count)
            for (row, entry) in zip(rows, sorted) {
                #expect(row.id == entry.id && row.start == entry.start && row.end == entry.end)
                #expect(row.comment == entry.comment && row.approximate == entry.approximate)
                #expect(row.typeName == (entry.typeID == parent.id ? parent.name : child.name))
                #expect(row.parentName == (entry.typeID == parent.id ? nil : parent.name))
                #expect(row.durationSeconds == (entry.isRunning ? Int(now.timeIntervalSince(entry.start)) : nil))
            }
        }
    }
}
