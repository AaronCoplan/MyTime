import Foundation

public enum ImportFileKind: Sendable {
    case myTime, aTimeLogger, unknown
}

/// Decides from the header row alone. A byte order mark, CRLF and surrounding spaces or case
/// differences in the header are tolerated; the decoders themselves are stricter.
public func detectImportFileKind(_ data: Data) -> ImportFileKind {
    var body = data[...]
    if body.starts(with: [0xEF, 0xBB, 0xBF]) { body = body.dropFirst(3) }
    // The aTimeLogger importer skips blank lines anywhere, including before the header.
    body = body.drop { $0 == UInt8(ascii: "\n") || $0 == UInt8(ascii: "\r") }
    let firstLine = body.prefix { $0 != UInt8(ascii: "\n") && $0 != UInt8(ascii: "\r") }
    guard let text = String(data: Data(firstLine), encoding: .utf8),
          let fields = try? CSV.parse(text).first
    else { return .unknown }
    let names = fields.map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
    if names == MyTimeCSV.header { return .myTime }
    if names.starts(with: ATimeLoggerImporter.requiredColumns) || names.starts(with: ATimeLoggerImporter.timedColumns) {
        return .aTimeLogger
    }
    return .unknown
}
