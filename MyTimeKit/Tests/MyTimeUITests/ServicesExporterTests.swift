import Foundation
import MyTimeCore
import Testing
@testable import MyTimeUI

@MainActor
@Suite struct ServicesExporterTests {
    let scratch: ScratchFolder
    let store: Store
    let settings: AppSettings
    let clock = TestClock(Date(timeIntervalSince1970: 1_796_000_000))
    let access = BookmarkFolderAccess(securityScoped: true)
    let delay = Duration.milliseconds(250)

    init() async throws {
        scratch = try ScratchFolder()
        store = try Store(location: .inMemory)
        settings = makeTestSettings()
    }

    private func makeExporter(access: (any ExportFolderAccess)? = nil) -> CSVAutoExporter {
        let clock = clock
        return CSVAutoExporter(store: store, settings: settings, folderAccess: access ?? self.access, delay: delay,
                               timeZone: TimeZone(identifier: "Europe/Berlin")!, clock: { clock.now })
    }

    private func useFolder(_ folder: URL) throws {
        settings.autoExportBookmark = try access.makeBookmark(for: folder)
        settings.autoExportFolderPath = folder.path
    }

    private func readRows(in folder: URL) throws -> [CSVEntryRow] {
        try MyTimeCSV.decode(Data(contentsOf: folder.appendingPathComponent(CSVAutoExporter.fileName)))
    }

    private func seed() async throws -> (work: ActivityType, coding: ActivityType) {
        let work = try await store.createType(name: "Work", parentID: nil, colorHex: nil)
        let coding = try await store.createType(name: "Coding", parentID: work.id, colorHex: nil)
        _ = try await store.createEntry(typeID: work.id, start: clock.now.addingTimeInterval(-7200),
                                        end: clock.now.addingTimeInterval(-3600), comment: "plain")
        _ = try await store.createEntry(typeID: coding.id, start: clock.now.addingTimeInterval(-5000),
                                        end: clock.now.addingTimeInterval(-4000), comment: "a, \"quoted\"\nsecond line")
        try await store.startTimer(typeID: coding.id, at: clock.now.addingTimeInterval(-600), exclusive: false)
        return (work, coding)
    }

    @Test func writesAtStartAndTheFileRoundTrips() async throws {
        _ = try await seed()
        let folder = try scratch.folder("Export")
        try useFolder(folder)
        settings.autoExportEnabled = true

        let exporter = makeExporter()
        exporter.start()
        #expect(await eventually { exporter.writeCount == 1 })

        let rows = try readRows(in: folder)
        let entries = try await store.allEntries()
        let types = try await store.allTypes()
        #expect(rows.count == entries.count)
        for row in rows {
            let entry = try #require(entries.first { $0.id == row.id })
            let type = try #require(types.first { $0.id == entry.typeID })
            #expect(row.typeName == type.name)
            #expect(row.parentName == type.parentID.flatMap { id in types.first { $0.id == id }?.name })
            #expect(row.start == entry.start)
            #expect(row.end == entry.end)
            #expect(row.comment == entry.comment)
        }
        #expect(settings.autoExportLastWritten == clock.now)
        #expect(settings.autoExportLastError == nil)
    }

    @Test func aBurstOfChangesIsOneWrite() async throws {
        let (work, _) = try await seed()
        let folder = try scratch.folder("Export")
        try useFolder(folder)
        settings.autoExportEnabled = true
        let exporter = makeExporter()
        exporter.start()
        #expect(await eventually { exporter.writeCount == 1 })

        for minute in 1...6 {
            let start = clock.now.addingTimeInterval(Double(-20_000 + minute * 120))
            _ = try await store.createEntry(typeID: work.id, start: start, end: start.addingTimeInterval(60),
                                            comment: "burst \(minute)")
        }
        // Nothing yet: the first change starts the delay and the others ride along.
        #expect(exporter.writeCount == 1)
        #expect(await eventually { exporter.writeCount == 2 })
        try await Task.sleep(for: delay * 4)
        #expect(exporter.writeCount == 2)
        #expect(try readRows(in: folder).filter { $0.comment.hasPrefix("burst") }.count == 6)
    }

    @Test func steadyChangesStillGetWrittenWithinTheDelayOfTheFirst() async throws {
        let (work, _) = try await seed()
        let folder = try scratch.folder("Export")
        try useFolder(folder)
        settings.autoExportEnabled = true
        let exporter = makeExporter()
        exporter.start()
        #expect(await eventually { exporter.writeCount == 1 })

        // A change every fifth of the delay, for three delays. Pushing the write back on every
        // change would write nothing until they stop.
        let first = ContinuousClock.now
        var writtenDuringChanges = 0
        for step in 1...15 {
            let start = clock.now.addingTimeInterval(Double(-30_000 + step * 120))
            _ = try await store.createEntry(typeID: work.id, start: start, end: start.addingTimeInterval(60),
                                            comment: "steady \(step)")
            try await Task.sleep(for: delay / 5)
            writtenDuringChanges = exporter.writeCount - 1
        }
        #expect(ContinuousClock.now - first >= delay * 3)
        #expect(writtenDuringChanges >= 1)
        #expect(await eventually { !exporter.hasUnwrittenChanges })
        #expect(try readRows(in: folder).filter { $0.comment.hasPrefix("steady") }.count == 15)
    }

    @Test func quittingWritesWhatIsWaitingWithoutWaitingForTheDelay() async throws {
        let (work, _) = try await seed()
        let folder = try scratch.folder("Export")
        try useFolder(folder)
        settings.autoExportEnabled = true
        let exporter = CSVAutoExporter(store: store, settings: settings, folderAccess: access, delay: .seconds(60),
                                       timeZone: TimeZone(identifier: "Europe/Berlin")!, clock: { [clock] in clock.now })
        exporter.start()
        #expect(await eventually { exporter.writeCount == 1 && !exporter.hasUnwrittenChanges })

        _ = try await store.createEntry(typeID: work.id, start: clock.now.addingTimeInterval(-90_000),
                                        end: clock.now.addingTimeInterval(-89_000), comment: "last change")
        #expect(await eventually { exporter.hasUnwrittenChanges })
        let started = ContinuousClock.now
        #expect(await exporter.finishWrites(within: .seconds(3)))
        #expect(ContinuousClock.now - started < .seconds(2))
        #expect(!exporter.hasUnwrittenChanges)
        #expect(exporter.writeCount == 2)
        #expect(try readRows(in: folder).contains { $0.comment == "last change" })
    }

    @Test func quittingGivesUpOnAWriteThatHangs() async throws {
        _ = try await seed()
        let folder = try scratch.folder("Export")
        try useFolder(folder)
        let exporter = makeExporter(access: HangingFolderAccess(seconds: 2))
        exporter.start()
        settings.autoExportEnabled = true
        #expect(await eventually { exporter.hasUnwrittenChanges })
        let started = ContinuousClock.now
        #expect(await exporter.finishWrites(within: .milliseconds(200)) == false)
        #expect(ContinuousClock.now - started < .seconds(1))
    }

    @Test func turningTheOptionOnWritesRightAway() async throws {
        _ = try await seed()
        let folder = try scratch.folder("Export")
        try useFolder(folder)
        let exporter = makeExporter()
        exporter.start()
        try await Task.sleep(for: delay * 2)
        #expect(exporter.writeCount == 0)

        settings.autoExportEnabled = true
        #expect(await eventually { exporter.writeCount == 1 })
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("mytime.csv").path))
    }

    @Test func pickingAnotherFolderWritesThere() async throws {
        _ = try await seed()
        try useFolder(try scratch.folder("First"))
        settings.autoExportEnabled = true
        let exporter = makeExporter()
        exporter.start()
        #expect(await eventually { exporter.writeCount == 1 })

        let second = try scratch.folder("Second")
        try useFolder(second)
        #expect(await eventually { exporter.writeCount == 2 })
        #expect(try readRows(in: second).count == (try await store.allEntries()).count)
    }

    @Test func disablingStopsWrites() async throws {
        let (work, _) = try await seed()
        let folder = try scratch.folder("Export")
        try useFolder(folder)
        settings.autoExportEnabled = true
        let exporter = makeExporter()
        exporter.start()
        #expect(await eventually { exporter.writeCount == 1 })
        let written = try await store.allEntries().count

        // A change is waiting out its delay when the option goes off.
        _ = try await store.createEntry(typeID: work.id, start: clock.now.addingTimeInterval(-30_000),
                                        end: clock.now.addingTimeInterval(-29_000), comment: "")
        settings.autoExportEnabled = false
        _ = try await store.createEntry(typeID: work.id, start: clock.now.addingTimeInterval(-40_000),
                                        end: clock.now.addingTimeInterval(-39_000), comment: "")
        await exporter.exportNow()
        try await Task.sleep(for: delay * 4)
        #expect(exporter.writeCount == 1)
        #expect(try readRows(in: folder).count == written)
    }

    @Test func noFolderMeansNoWrite() async throws {
        _ = try await seed()
        settings.autoExportEnabled = true
        let exporter = makeExporter()
        exporter.start()
        await exporter.exportNow()
        #expect(exporter.writeCount == 0)
        #expect(settings.autoExportLastError == nil)
    }

    @Test func aFolderThatIsGoneAsksToChooseAgain() async throws {
        _ = try await seed()
        let folder = try scratch.folder("Doomed")
        try useFolder(folder)
        try FileManager.default.removeItem(at: folder)
        settings.autoExportEnabled = true
        let exporter = makeExporter()
        exporter.start()

        #expect(await eventually { settings.autoExportLastError != nil })
        #expect(settings.autoExportLastError == "Choose the folder again")
        #expect(settings.autoExportLastWritten == nil)
        #expect(exporter.writeCount == 0)
    }

    @Test func garbageBookmarkAsksToChooseAgain() async throws {
        settings.autoExportBookmark = Data("not a bookmark".utf8)
        settings.autoExportEnabled = true
        let exporter = makeExporter()
        await exporter.exportNow()
        #expect(settings.autoExportLastError == "Choose the folder again")
    }

    @Test func aFailingWriteRecordsTheErrorAndASuccessClearsIt() async throws {
        _ = try await seed()
        let folder = try scratch.folder("Export")
        // A directory where the file should go makes the write fail.
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("mytime.csv"),
                                                withIntermediateDirectories: true)
        try useFolder(folder)
        settings.autoExportEnabled = true
        let exporter = makeExporter()
        await exporter.exportNow()
        let message = try #require(settings.autoExportLastError)
        #expect(!message.isEmpty)
        #expect(message != "Choose the folder again")
        #expect(settings.autoExportLastWritten == nil)

        try FileManager.default.removeItem(at: folder.appendingPathComponent("mytime.csv"))
        await exporter.exportNow()
        #expect(settings.autoExportLastError == nil)
        #expect(settings.autoExportLastWritten == clock.now)
        #expect(exporter.writeCount == 1)
    }

    @Test func aStaleBookmarkIsReplacedAndTheNewPathShown() async throws {
        _ = try await seed()
        let folder = try scratch.folder("Renamed")
        settings.autoExportBookmark = Data("old".utf8)
        settings.autoExportFolderPath = "/somewhere/Old name"
        settings.autoExportEnabled = true
        let exporter = makeExporter(access: StaleAccess(folder: folder))
        await exporter.exportNow()
        #expect(exporter.writeCount == 1)
        #expect(settings.autoExportBookmark == Data("fresh".utf8))
        #expect(settings.autoExportFolderPath == folder.path(percentEncoded: false))
    }

    @Test func aFolderInTheTrashAsksToChooseAgain() async throws {
        _ = try await seed()
        let folder = try scratch.folder(".Trash").appendingPathComponent("Export", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try useFolder(folder)
        settings.autoExportEnabled = true
        let exporter = makeExporter()
        await exporter.exportNow()
        #expect(settings.autoExportLastError == "Choose the folder again")
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("mytime.csv").path))
    }

    @Test func theSnapshotHasATypeForEveryEntry() async throws {
        _ = try await seed()
        let (entries, types) = try await CSVAutoExporter.snapshot(of: store)
        #expect(entries.count == 4)
        #expect(entries.allSatisfy { entry in types.contains { $0.id == entry.typeID } })
    }
}

/// Resolves any bookmark to `folder` and reports it as stale.
private struct StaleAccess: ExportFolderAccess {
    let folder: URL
    func withFolder<T>(bookmark: Data, _ body: (URL) throws -> T) throws -> (value: T, refreshed: Data?) {
        (try body(folder), Data("fresh".utf8))
    }
}

/// A folder whose writes take a long time, as on a stalled network volume.
private struct HangingFolderAccess: ExportFolderAccess {
    let seconds: Double

    func withFolder<T>(bookmark: Data, _ body: (URL) throws -> T) throws -> (value: T, refreshed: Data?) {
        Thread.sleep(forTimeInterval: seconds)
        throw ExportFolderUnavailable()
    }
}
