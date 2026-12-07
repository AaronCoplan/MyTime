import Foundation
import Testing
@testable import MyTimeCore

@Suite struct BackupTests {
    private func populatedStore(at url: URL) async throws -> Store {
        let store = try Store(location: .file(url))
        let work = try await store.createType(name: "Work", parentID: nil, colorHex: nil)
        let coding = try await store.createType(name: "Coding", parentID: work.id, colorHex: nil)
        _ = try await store.createEntry(typeID: coding.id, start: t(0), end: t(600), comment: "a, \"b\"\nc")
        try await store.startTimer(typeID: coding.id, at: t(1000), exclusive: false)
        return store
    }

    @Test func backupOpensAndHasTheSameRows() async throws {
        let dir = try TemporaryDirectory()
        let store = try await populatedStore(at: dir.file("live.sqlite"))
        let target = dir.file("copy.sqlite")
        try await store.backup(to: target)

        // A single self-contained file, not a WAL database needing sidecars.
        let mode = try SQLiteConnection(location: .file(target), readOnly: true).scalarText("PRAGMA journal_mode")
        #expect(mode == "delete")

        let copy = try Store(location: .file(target))
        #expect(Set(try await copy.allTypes()) == Set(try await store.allTypes()))
        #expect(try await copy.allEntries() == (try await store.allEntries()))
        #expect(try await copy.integrityCheck())
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: dir.url.path).filter { $0.hasSuffix(".partial") }
        #expect(leftovers.isEmpty)
    }

    @Test func backupReplacesAnExistingFile() async throws {
        let dir = try TemporaryDirectory()
        let target = dir.file("copy.sqlite")
        try Data("old".utf8).write(to: target)
        let store = try Store(location: .inMemory)
        _ = try await store.createType(name: "Home", parentID: nil, colorHex: nil)
        try await store.backup(to: target)
        #expect(try await Store(location: .file(target)).allTypes().map(\.name) == ["Home"])
    }
}

@Suite struct BackupRotationTests {
    private var newYork: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar
    }

    /// 2026-12-06 22:30 in New York, which is already 2026-12-07 in UTC.
    private let now = Date(timeIntervalSince1970: 1_796_614_200)

    @Test func fileNameUsesTheCalendarsDay() {
        #expect(BackupRotation.fileName(for: now, calendar: newYork) == "mytime-2026-12-06.sqlite")
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        #expect(BackupRotation.fileName(for: now, calendar: utc) == "mytime-2026-12-07.sqlite")
        var buddhist = Calendar(identifier: .buddhist)
        buddhist.timeZone = newYork.timeZone
        #expect(BackupRotation.fileName(for: now, calendar: buddhist) == "mytime-2026-12-06.sqlite")
    }

    @Test func onlyTheExactPatternCounts() {
        #expect(BackupRotation.isBackupFileName("mytime-2026-01-31.sqlite"))
        for name in ["mytime-2026-1-31.sqlite", "MyTime-2026-01-31.sqlite", "mytime-2026-01-31.sqlite.bak",
                     "mytime-2026-01-31.sqlite-wal", "xmytime-2026-01-31.sqlite", "mytime-2026_01_31.sqlite",
                     "mytime-２０２６-01-31.sqlite", "mytime-2026-01-3١.sqlite", "mytime-2026-01-31.SQLITE", ""] {
            #expect(!BackupRotation.isBackupFileName(name), "\(name)")
        }
    }

    @Test func keepsExactlyNAndTouchesNothingElse() async throws {
        let dir = try TemporaryDirectory()
        let backups = dir.url.appending(path: "Backups", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: backups, withIntermediateDirectories: true)
        let fileManager = FileManager.default
        for day in 1...5 {
            try Data().write(to: backups.appending(path: "mytime-2026-11-0\(day).sqlite"))
        }
        let bystanders = ["mytime-2026-01-01.sqlite.bak", "notes.txt", "mytime-2026-1-01.sqlite",
                          "MyTime-2025-01-01.sqlite", "mytime-2025-01-01.sqlite-wal"]
        for name in bystanders { try Data("keep".utf8).write(to: backups.appending(path: name)) }
        // A directory with a matching name is not a backup file and must survive.
        try fileManager.createDirectory(at: backups.appending(path: "mytime-2020-01-01.sqlite"),
                                        withIntermediateDirectories: false)

        let store = try Store(location: .inMemory)
        _ = try await store.createType(name: "Home", parentID: nil, colorHex: nil)
        let outcome = try await BackupRotation.run(store: store, directory: backups, keep: 3, now: now, calendar: newYork)

        let today = backups.appending(path: "mytime-2026-12-06.sqlite")
        #expect(outcome.created?.lastPathComponent == today.lastPathComponent)
        #expect(outcome.deleted.map(\.lastPathComponent)
                == ["mytime-2026-11-01.sqlite", "mytime-2026-11-02.sqlite", "mytime-2026-11-03.sqlite"])
        let remaining = Set(try fileManager.contentsOfDirectory(atPath: backups.path))
        #expect(remaining == Set(bystanders + ["mytime-2020-01-01.sqlite", "mytime-2026-11-04.sqlite",
                                               "mytime-2026-11-05.sqlite", "mytime-2026-12-06.sqlite"]))
        #expect(try await Store(location: .file(today)).allTypes().map(\.name) == ["Home"])

        // Running again the same day writes nothing and deletes nothing.
        let again = try await BackupRotation.run(store: store, directory: backups, keep: 3, now: now, calendar: newYork)
        #expect(again == BackupRotation.Outcome(created: nil, deleted: []))
    }

    @Test func createsTheDirectoryAndKeepsTodaysBackupEvenWithKeepZero() async throws {
        let dir = try TemporaryDirectory()
        let backups = dir.url.appending(path: "nested/Backups", directoryHint: .isDirectory)
        let store = try Store(location: .inMemory)
        let outcome = try await BackupRotation.run(store: store, directory: backups, keep: 0, now: now, calendar: newYork)
        #expect(outcome.deleted.isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: backups.path) == ["mytime-2026-12-06.sqlite"])
    }

    @Test func aFutureDatedBackupNeverEvictsTodays() async throws {
        let dir = try TemporaryDirectory()
        try Data("future".utf8).write(to: dir.file("mytime-2099-01-01.sqlite"))
        let store = try Store(location: .inMemory)
        let outcome = try await BackupRotation.run(store: store, directory: dir.url, keep: 1, now: now, calendar: newYork)
        #expect(outcome.created?.lastPathComponent == "mytime-2026-12-06.sqlite")
        #expect(outcome.deleted.isEmpty)
        #expect(Set(try FileManager.default.contentsOfDirectory(atPath: dir.url.path))
                == ["mytime-2026-12-06.sqlite", "mytime-2099-01-01.sqlite"])
    }

    /// Files written in no particular order, some dated after today: today's plus the newest
    /// `keep - 1` earlier ones stay, later-dated files are untouched, older ones go.
    @Test func keepsTodayAndTheNewestEarlierOnesWhateverTheOrderAndIgnoresLaterDates() async throws {
        let dir = try TemporaryDirectory()
        let names = ["mytime-2026-12-01.sqlite", "mytime-2027-03-01.sqlite", "mytime-2026-11-30.sqlite",
                     "mytime-2026-12-07.sqlite", "mytime-2026-12-05.sqlite", "mytime-2025-12-31.sqlite",
                     "mytime-2026-12-03.sqlite", "mytime-2030-01-01.sqlite", "mytime-2026-12-06.sqlite"]
        for name in names { try Data(name.utf8).write(to: dir.file(name)) }
        let store = try Store(location: .inMemory)

        let outcome = try await BackupRotation.run(store: store, directory: dir.url, keep: 3, now: now, calendar: newYork)
        // Today's already existed, so it is not rewritten.
        #expect(outcome.created == nil)
        #expect(try Data(contentsOf: dir.file("mytime-2026-12-06.sqlite")) == Data("mytime-2026-12-06.sqlite".utf8))
        #expect(outcome.deleted.map(\.lastPathComponent)
                == ["mytime-2025-12-31.sqlite", "mytime-2026-11-30.sqlite", "mytime-2026-12-01.sqlite"])
        #expect(Set(try FileManager.default.contentsOfDirectory(atPath: dir.url.path))
                == ["mytime-2026-12-03.sqlite", "mytime-2026-12-05.sqlite", "mytime-2026-12-06.sqlite",
                    "mytime-2026-12-07.sqlite", "mytime-2027-03-01.sqlite", "mytime-2030-01-01.sqlite"])
    }

    /// A folder under today's backup name is not today's backup and not ours to replace: the run
    /// fails, the folder and its contents stay, and no older backup is deleted.
    @Test func aFolderNamedLikeTodaysBackupFailsTheRunAndTouchesNothing() async throws {
        let dir = try TemporaryDirectory()
        let folder = dir.file("mytime-2026-12-06.sqlite")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("mine".utf8).write(to: folder.appending(path: "note.txt"))
        try Data("older".utf8).write(to: dir.file("mytime-2026-12-05.sqlite"))
        let store = try Store(location: .inMemory)

        await #expect(throws: BackupRotation.Failure.nameTakenByNonFile(folder)) {
            try await BackupRotation.run(store: store, directory: dir.url, keep: 1, now: now, calendar: newYork)
        }
        #expect(try Data(contentsOf: folder.appending(path: "note.txt")) == Data("mine".utf8))
        #expect(try Data(contentsOf: dir.file("mytime-2026-12-05.sqlite")) == Data("older".utf8))
        #expect(Set(try FileManager.default.contentsOfDirectory(atPath: dir.url.path))
                == ["mytime-2026-12-05.sqlite", "mytime-2026-12-06.sqlite"])
        #expect(BackupRotation.Failure.nameTakenByNonFile(folder).errorDescription?
                    .contains("mytime-2026-12-06.sqlite") == true)
    }

    /// A link under today's backup name fails the run too, even one that points at a backup file.
    @Test func aLinkNamedLikeTodaysBackupFailsTheRunAndTouchesNothing() async throws {
        let dir = try TemporaryDirectory()
        let older = dir.file("mytime-2026-12-05.sqlite")
        let link = dir.file("mytime-2026-12-06.sqlite")
        try Data("older".utf8).write(to: older)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: older)
        let store = try Store(location: .inMemory)

        await #expect(throws: BackupRotation.Failure.nameTakenByNonFile(link)) {
            try await BackupRotation.run(store: store, directory: dir.url, keep: 1, now: now, calendar: newYork)
        }
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link.path) == older.path)
        #expect(try Data(contentsOf: older) == Data("older".utf8))
    }
}
