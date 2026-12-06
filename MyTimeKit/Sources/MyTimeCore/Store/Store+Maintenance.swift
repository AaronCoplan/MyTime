import Foundation

extension Store {
    /// Writes a consistent copy of the database to `url` with SQLite's online backup API.
    /// The copy is a single self-contained file (rollback journal, not WAL). It is built beside
    /// `url` and moved into place, so `url` never holds a partial backup.
    public func backup(to url: URL) throws {
        let fileManager = FileManager.default
        let directory = url.deletingLastPathComponent()
        let partial = directory.appending(path: ".\(url.lastPathComponent).\(UUID().uuidString).partial",
                                          directoryHint: .notDirectory)
        defer { try? fileManager.removeItem(at: partial) }
        do {
            try db.closeStaleTransaction()
            let destination = try SQLiteConnection(location: .file(partial))
            try destination.execute("PRAGMA synchronous = FULL; PRAGMA fullfsync = ON;")
            try db.backup(into: destination)
            // The copy inherits the WAL flag from the source header; a backup should not need sidecar files.
            try destination.execute("PRAGMA journal_mode = DELETE")
        } catch {
            throw Self.storeError(error)
        }
        if fileManager.fileExists(atPath: url.path(percentEncoded: false)) {
            _ = try fileManager.replaceItemAt(url, withItemAt: partial)
        } else {
            try fileManager.moveItem(at: partial, to: url)
        }
    }

    /// True when SQLite's integrity check and foreign key check both find nothing wrong.
    public func integrityCheck() throws -> Bool {
        try read {
            let integrity = try db.query("PRAGMA integrity_check") { $0.text(0) }
            let foreignKeyProblems = try db.query("PRAGMA foreign_key_check") { _ in true }
            return integrity == ["ok"] && foreignKeyProblems.isEmpty
        }
    }
}
