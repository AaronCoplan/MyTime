import Foundation

/// Connection settings and the ordered list of schema migrations.
enum Schema {
    /// "MyTi" in the database header, so a stray SQLite file is not mistaken for ours.
    static let applicationID: Int32 = 1_299_797_097

    /// Step `n` (0-based) takes the database from `user_version` n to n + 1.
    static let migrations: [@Sendable (SQLiteConnection) throws -> Void] = [
        { try $0.execute(version1) },
    ]

    static var currentVersion: Int { migrations.count }

    /// Opens the way the store does: identity first, so a file that is not ours is refused before
    /// any setting (such as the journal mode) is written to it; then settings; then migrations.
    static func prepare(_ db: SQLiteConnection) throws {
        try db.execute("PRAGMA busy_timeout = 2000")
        try checkIdentity(db)
        try configure(db)
        try migrate(db)
    }

    /// Refuses a database that is not MyTime's, then one written by a newer MyTime.
    /// Ours always carries `applicationID` from the first migration on, so a file without it must
    /// be completely empty.
    static func checkIdentity(_ db: SQLiteConnection) throws {
        let appID = try db.applicationID
        let found = try db.userVersion
        if appID != applicationID {
            let tables = try db.scalarInt("SELECT count(*) FROM sqlite_schema") ?? 0
            if appID != 0 || found != 0 || tables > 0 { throw StoreError.notAMyTimeDatabase }
        }
        if found > currentVersion {
            throw StoreError.databaseTooNew(version: found, supported: currentVersion)
        }
    }

    /// Pragmas that apply per connection and must be set on every open.
    static func configure(_ db: SQLiteConnection) throws {
        try db.execute("""
            PRAGMA busy_timeout = 2000;
            PRAGMA journal_mode = WAL;
            PRAGMA synchronous = FULL;
            PRAGMA fullfsync = ON;
            PRAGMA checkpoint_fullfsync = ON;
            PRAGMA foreign_keys = ON;
            """)
        // foreign_keys is silently ignored inside a transaction; the rules depend on it.
        guard try db.scalarInt("PRAGMA foreign_keys") == 1 else {
            throw SQLiteError(code: 1, extendedCode: 1, message: "foreign keys could not be enabled",
                              sql: "PRAGMA foreign_keys = ON")
        }
    }

    /// Brings the database up to `currentVersion`, one transaction per step.
    static func migrate(_ db: SQLiteConnection) throws {
        try checkIdentity(db)
        let found = try db.userVersion
        for version in found..<currentVersion {
            _ = try db.immediateTransaction {
                try migrations[version](db)
                if version == 0 { try db.setApplicationID(applicationID) }
                try db.setUserVersion(version + 1)
            }
        }
    }

    static let version1 = """
        CREATE TABLE import_batch (
          id TEXT PRIMARY KEY NOT NULL,
          source TEXT NOT NULL,
          file_name TEXT NOT NULL,
          file_sha256 TEXT NOT NULL UNIQUE,
          imported_at INTEGER NOT NULL,
          entry_count INTEGER NOT NULL
        ) STRICT;

        CREATE TABLE activity_type (
          id TEXT PRIMARY KEY NOT NULL,
          name TEXT NOT NULL CHECK (length(trim(name)) > 0),
          parent_id TEXT REFERENCES activity_type(id) ON DELETE RESTRICT,
          color TEXT NOT NULL,
          sort_order INTEGER NOT NULL DEFAULT 0,
          archived_at INTEGER,
          created_by_batch_id TEXT REFERENCES import_batch(id) ON DELETE SET NULL,
          CHECK (parent_id IS NULL OR parent_id <> id)
        ) STRICT;
        CREATE UNIQUE INDEX activity_type_name ON activity_type(name COLLATE NOCASE);
        CREATE INDEX activity_type_parent ON activity_type(parent_id) WHERE parent_id IS NOT NULL;

        CREATE TRIGGER activity_type_nest_one_level_insert
        BEFORE INSERT ON activity_type
        WHEN NEW.parent_id IS NOT NULL AND (
          (SELECT parent_id FROM activity_type WHERE id = NEW.parent_id) IS NOT NULL
          OR EXISTS (SELECT 1 FROM activity_type WHERE parent_id = NEW.id)
        )
        BEGIN
          SELECT RAISE(ABORT, 'activity types nest only one level');
        END;

        CREATE TRIGGER activity_type_nest_one_level_update
        BEFORE UPDATE OF parent_id ON activity_type
        WHEN NEW.parent_id IS NOT NULL AND (
          (SELECT parent_id FROM activity_type WHERE id = NEW.parent_id) IS NOT NULL
          OR EXISTS (SELECT 1 FROM activity_type WHERE parent_id = OLD.id)
        )
        BEGIN
          SELECT RAISE(ABORT, 'activity types nest only one level');
        END;

        CREATE TABLE entry (
          id TEXT PRIMARY KEY NOT NULL,
          type_id TEXT NOT NULL REFERENCES activity_type(id) ON DELETE RESTRICT,
          start_at INTEGER NOT NULL,
          end_at INTEGER,
          comment TEXT NOT NULL DEFAULT '',
          approximate INTEGER NOT NULL DEFAULT 0 CHECK (approximate IN (0, 1)),
          import_batch_id TEXT REFERENCES import_batch(id) ON DELETE RESTRICT,
          CHECK (end_at IS NULL OR end_at >= start_at)
        ) STRICT;
        CREATE UNIQUE INDEX entry_one_running_per_type ON entry(type_id) WHERE end_at IS NULL;
        CREATE INDEX entry_start ON entry(start_at);
        CREATE INDEX entry_type_start ON entry(type_id, start_at);
        CREATE INDEX entry_import_batch ON entry(import_batch_id) WHERE import_batch_id IS NOT NULL;
        """
}
