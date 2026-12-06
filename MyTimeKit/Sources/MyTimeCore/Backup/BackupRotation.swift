import Foundation

/// Daily backups named `mytime-YYYY-MM-DD.sqlite`, keeping the newest few.
public enum BackupRotation {
    public struct Outcome: Sendable, Hashable {
        /// The backup written by this run, or nil when today's already existed.
        public var created: URL?
        /// Old backups removed by this run, oldest first.
        public var deleted: [URL]

        public init(created: URL?, deleted: [URL]) {
            self.created = created
            self.deleted = deleted
        }
    }

    /// Why a run wrote and deleted nothing.
    public enum Failure: Error, Sendable, Hashable, LocalizedError {
        /// Something that is not a regular file (a folder, a link) has today's backup name. It is
        /// not ours to replace, and without today's backup no older one may be deleted.
        case nameTakenByNonFile(URL)

        public var errorDescription: String? {
            switch self {
            case .nameTakenByNonFile(let url):
                "Today’s backup could not be written because “\(url.lastPathComponent)” in the backups "
                    + "folder is not a backup file. Move or rename it."
            }
        }
    }

    /// The backup file name for the day containing `date` in `calendar`'s time zone.
    /// Always Gregorian digits, whatever calendar the user has, so names sort by date.
    public static func fileName(for date: Date, calendar: Calendar) -> String {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        let parts = gregorian.dateComponents([.year, .month, .day], from: date)
        return "mytime-" + pad(parts.year ?? 0, 4) + "-" + pad(parts.month ?? 0, 2) + "-" + pad(parts.day ?? 0, 2) + ".sqlite"
    }

    /// True only for names of exactly the form `mytime-DDDD-DD-DD.sqlite` (ASCII digits).
    public static func isBackupFileName(_ name: String) -> Bool {
        let bytes = Array(name.utf8)
        let prefix = Array("mytime-".utf8)
        let suffix = Array(".sqlite".utf8)
        guard bytes.count == prefix.count + 10 + suffix.count,
              bytes.starts(with: prefix), bytes.reversed().starts(with: suffix.reversed()) else { return false }
        let date = bytes[prefix.count..<(prefix.count + 10)]
        for (offset, byte) in date.enumerated() {
            let isDash = offset == 4 || offset == 7
            if isDash ? byte != UInt8(ascii: "-") : !(UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte) {
                return false
            }
        }
        return true
    }

    /// Writes today's backup into `directory` unless it already exists, then keeps today's plus the
    /// newest `keep - 1` earlier ones and deletes the older rest. Today's backup is never deleted,
    /// whatever `keep` is. Files dated after today (left by a wrong clock, a time zone change or a
    /// restored folder) are neither counted nor deleted. Only regular files whose names pass
    /// `isBackupFileName` are ever deleted. Only a regular file counts as today's backup; anything
    /// else under its name (a folder, a link, even one to a file) makes the run throw
    /// `Failure.nameTakenByNonFile` before it writes or deletes anything.
    @discardableResult
    public static func run(store: Store, directory: URL, keep: Int, now: Date, calendar: Calendar) async throws -> Outcome {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)

        let todayName = fileName(for: now, calendar: calendar)
        let today = directory.appending(path: todayName, directoryHint: .notDirectory)
        var created: URL?
        // Not following links: a link to a file is not a backup we wrote.
        switch (try? fileManager.attributesOfItem(atPath: today.path(percentEncoded: false)))?[.type] as? FileAttributeType {
        case nil:
            try await store.backup(to: today)
            created = today
        case .typeRegular?:
            break
        default:
            throw Failure.nameTakenByNonFile(today)
        }

        // Names sort by date, so "earlier than today" is a string comparison.
        let earlier = try fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isRegularFileKey])
            .filter { url in
                isBackupFileName(url.lastPathComponent) && url.lastPathComponent < todayName
                    && (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
            }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }

        let excess = max(0, earlier.count - (max(keep, 1) - 1))
        let doomed = Array(earlier.prefix(excess))
        for url in doomed { try fileManager.removeItem(at: url) }
        return Outcome(created: created, deleted: doomed)
    }

    private static func pad(_ value: Int, _ width: Int) -> String {
        let digits = String(value)
        return String(repeating: "0", count: max(0, width - digits.count)) + digits
    }
}
