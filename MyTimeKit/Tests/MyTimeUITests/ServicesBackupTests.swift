import Foundation
import MyTimeCore
import Testing
@testable import MyTimeUI

@MainActor
@Suite struct ServicesBackupTests {
    let scratch: ScratchFolder
    let store: Store
    let settings: AppSettings
    let calendar = gregorian()
    let clock: TestClock

    init() async throws {
        scratch = try ScratchFolder()
        store = try Store(location: .inMemory)
        _ = try await store.createType(name: "Work", parentID: nil, colorHex: nil)
        settings = makeTestSettings()
        clock = TestClock(calendar.date(from: DateComponents(year: 2026, month: 12, day: 6, hour: 9, minute: 2))!)
    }

    private var directory: URL { scratch.url.appendingPathComponent("Backups", isDirectory: true) }

    private func makeScheduler(interval: Duration = .seconds(3600)) -> BackupScheduler {
        let clock = clock
        return BackupScheduler(store: store, directory: directory, settings: settings, calendar: calendar,
                               interval: interval, clock: { clock.now })
    }

    private func backupNames() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: directory.path).filter(BackupRotation.isBackupFileName).sorted()
    }

    @Test func writesTodaysBackupOnceAndRecordsWhen() async throws {
        let scheduler = makeScheduler()
        let first = await scheduler.runOnce()
        #expect(first?.created?.lastPathComponent == "mytime-2026-12-06.sqlite")
        #expect(settings.lastBackup == clock.now)
        let written = clock.now

        clock.advance(by: 3600)
        let second = await scheduler.runOnce()
        #expect(second != nil)
        #expect(second?.created == nil)
        #expect(settings.lastBackup == written)
        #expect(try backupNames() == ["mytime-2026-12-06.sqlite"])

        let copy = try Store(location: .file(directory.appendingPathComponent("mytime-2026-12-06.sqlite")))
        #expect(try await copy.allTypes().map(\.name) == ["Work"])
    }

    @Test func theKeepCountInForceAtEachRunApplies() async throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for day in 1...20 {
            let name = String(format: "mytime-2026-11-%02d.sqlite", day)
            try Data("old".utf8).write(to: directory.appendingPathComponent(name))
        }
        settings.backupKeepCount = 30
        let scheduler = makeScheduler()
        await scheduler.runOnce()
        #expect(try backupNames().count == 21)

        settings.backupKeepCount = 14
        clock.advance(by: 86_400)
        await scheduler.runOnce()
        let names = try backupNames()
        #expect(names.count == 14)
        #expect(names.last == "mytime-2026-12-07.sqlite")
        #expect(names.first == "mytime-2026-11-09.sqlite")
    }

    @Test func runsAtStartAndThenEveryInterval() async throws {
        let scheduler = makeScheduler(interval: .milliseconds(30))
        scheduler.start()
        defer { scheduler.stop() }
        #expect(await eventually { (try? backupNames().count) == 1 && settings.lastBackup == clock.now })
        #expect(settings.lastBackup == clock.now)

        clock.advance(by: 86_400)
        #expect(await eventually { (try? backupNames().count) == 2 && settings.lastBackup == clock.now })
        #expect(try backupNames().last == "mytime-2026-12-07.sqlite")
        #expect(settings.lastBackup == clock.now)
    }

    @Test func aFailureIsRecordedWithoutABackupTime() async throws {
        // A file where the folder should be.
        try Data().write(to: directory)
        let scheduler = makeScheduler()
        let outcome = await scheduler.runOnce()
        #expect(outcome == nil)
        #expect(scheduler.lastError != nil)
        #expect(settings.lastBackup == nil)
    }
}
