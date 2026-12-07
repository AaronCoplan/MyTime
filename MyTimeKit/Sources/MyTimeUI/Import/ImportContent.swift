import Foundation
import MyTimeCore

/// What a chosen file turned out to be, ready for the sheet to show.
enum ImportContent: Sendable {
    case aTimeLogger(ATimeLoggerImport, alreadyImported: ImportBatch?)
    case myTime(rows: [CSVEntryRow], outcome: CSVImportOutcome, lineCount: Int)
    /// The file is one of the two formats but has problems, each as "Line N: …".
    case problems(kind: ImportFileKind, lines: [String], lineCount: Int)
    case unknown(lineCount: Int)
    /// The file could not be read at all.
    case unreadable(String)

    /// Reads and examines the file. Parsing runs off the main actor; an aTimeLogger export can
    /// have thousands of rows.
    @concurrent
    static func load(_ url: URL, store: Store, calendar: Calendar) async -> ImportContent {
        let data: Data
        do {
            data = try await read(url)
        } catch {
            return .unreadable((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
        }
        let lineCount = physicalLineCount(data)
        switch detectImportFileKind(data) {
        case .aTimeLogger:
            do {
                let parsed = try await parseATimeLogger(data, fileName: url.lastPathComponent, calendar: calendar)
                let batches = (try? await store.importBatches()) ?? []
                return .aTimeLogger(parsed, alreadyImported: batches.first { $0.fileSHA256 == parsed.fileSHA256 })
            } catch let error as ATimeLoggerImportError {
                return .problems(kind: .aTimeLogger, lines: error.issues.map(\.description), lineCount: lineCount)
            } catch {
                return .unreadable(String(describing: error))
            }
        case .myTime:
            do {
                let rows = try await decodeMyTime(data)
                let outcome = try await store.previewCSVImport(rows)
                return .myTime(rows: rows, outcome: outcome, lineCount: lineCount)
            } catch {
                return .problems(kind: .myTime, lines: problemLines(error), lineCount: lineCount)
            }
        case .unknown:
            return .unknown(lineCount: lineCount)
        }
    }

    /// Each problem as "Line N: …", for decode errors and for rows the store refused.
    static func problemLines(_ error: any Error) -> [String] {
        switch error {
        case let error as MyTimeCSVError:
            return error.issues.map(\.description)
        case let error as ATimeLoggerImportError:
            return error.issues.map(\.description)
        case StoreError.csvRow(let line, let reason):
            return ["Line \(line): \(describe(reason))"]
        case let error as StoreError:
            return [describe(error)]
        default:
            return [(error as? LocalizedError)?.errorDescription ?? String(describing: error)]
        }
    }

    static func describe(_ error: StoreError) -> String {
        switch error {
        case .emptyTypeName: "empty type"
        case .duplicateTypeName(let name): "another type is already called \"\(name)\""
        case .wouldNestMoreThanOneLevel: "types nest only one level deep"
        case .typeIsArchived: "the type is archived"
        case .typeAlreadyRunning: "the type already has a running entry"
        case .endBeforeStart: "end is before start"
        case .csvRow(let line, let reason): "Line \(line): \(describe(reason))"
        case .missingDuration: "a row for a running entry needs a duration"
        case .cannotMoveRunningEntry:
            "this entry’s timer is still running under another type; stop the timer, then import again"
        case .database(let error): String(describing: error)
        // A sentence rather than the name of the enum case.
        default: AppAlert.message(for: error)
        }
    }

    static func physicalLineCount(_ data: Data) -> Int {
        guard !data.isEmpty else { return 0 }
        let newlines = data.reduce(0) { $0 + ($1 == UInt8(ascii: "\n") ? 1 : 0) }
        return data.last == UInt8(ascii: "\n") ? newlines : newlines + 1
    }

    @concurrent
    private static func read(_ url: URL) async throws -> Data {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        return try Data(contentsOf: url)
    }

    @concurrent
    private static func parseATimeLogger(_ data: Data, fileName: String, calendar: Calendar) async throws
        -> ATimeLoggerImport
    {
        try ATimeLoggerImporter.parse(data, fileName: fileName, calendar: calendar)
    }

    @concurrent
    private static func decodeMyTime(_ data: Data) async throws -> [CSVEntryRow] {
        try MyTimeCSV.decode(data)
    }
}
