import Foundation
import Testing
@testable import MyTimeCore

/// Runs against a real aTimeLogger export only when `MYTIME_ATIMELOGGER_SAMPLE` names one. The file
/// is personal data and is never part of the repository; this test asserts structure, not content.
@Suite struct ATimeLoggerSampleTests {
    static let samplePath = ProcessInfo.processInfo.environment["MYTIME_ATIMELOGGER_SAMPLE"]

    @Test(.enabled(if: samplePath != nil, "set MYTIME_ATIMELOGGER_SAMPLE to an aTimeLogger export"))
    func realExportKeepsItsStructure() throws {
        let url = URL(fileURLWithPath: Self.samplePath!)
        let data = try Data(contentsOf: url)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: ProcessInfo.processInfo.environment["MYTIME_ATIMELOGGER_TZ"]
            ?? TimeZone.current.identifier)!

        #expect(detectImportFileKind(data) == .aTimeLogger)
        let clock = ContinuousClock()
        let started = clock.now
        let imp = try ATimeLoggerImporter.parse(data, fileName: url.lastPathComponent, calendar: calendar)
        let elapsed = clock.now - started

        let text = data.utf8TextDroppingBOM!
        let sourceRows = try ATimeLoggerImporter.readEntries(text)
        #expect(imp.entries.count == sourceRows.count)
        #expect(imp.types.reduce(0) { $0 + $1.entryCount } == sourceRows.count)
        #expect(imp.entries.reduce(0) { $0 + Int($1.end.timeIntervalSince($1.start)) }
                == sourceRows.reduce(0) { $0 + $1.duration })

        var byType: [String: [DateInterval]] = [:]
        for e in imp.entries { byType[e.typeName, default: []].append(DateInterval(start: e.start, end: e.end)) }
        for summary in imp.types {
            let intervals = byType[summary.name] ?? []
            let sum = intervals.reduce(0) { $0 + $1.duration }
            #expect(sum == Double(summary.totalSeconds))
            #expect(unionSeconds(intervals) == sum, "\(summary.name) overlaps itself")
        }
        #expect(imp.dateMismatchCount <= 10)

        var childOutside = 0.0
        for summary in imp.types {
            guard let parent = summary.suggestedParentName else { continue }
            let p = byType[parent] ?? [], c = byType[summary.name] ?? []
            childOutside += unionSeconds(p + c) - unionSeconds(p)
        }
        print("""
            aTimeLogger sample: \(imp.entries.count) entries, \(imp.types.count) types, \
            \(imp.crossMidnightCount) cross midnight, \(imp.dateMismatchCount) date mismatches, \
            child outside suggested parent \(Int(childOutside)) s, parsed in \(elapsed), \
            \(imp.lineCount) lines, suggested parents \(imp.types.count { $0.suggestedParentName != nil })
            """)
    }

    func unionSeconds(_ intervals: [DateInterval]) -> Double {
        var total = 0.0
        var current: DateInterval?
        for i in intervals.sorted(by: { $0.start < $1.start }) {
            if let c = current, i.start <= c.end {
                current = DateInterval(start: c.start, end: max(c.end, i.end))
            } else {
                if let c = current { total += c.duration }
                current = i
            }
        }
        return total + (current?.duration ?? 0)
    }
}
