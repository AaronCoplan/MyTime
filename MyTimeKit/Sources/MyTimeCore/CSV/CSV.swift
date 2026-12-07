import Foundation

/// A CSV text that cannot be read.
public struct CSVError: Error, Hashable, Sendable, CustomStringConvertible {
    public enum Kind: Hashable, Sendable {
        /// A quoted field is still open at the end of the text.
        case unterminatedQuote
    }

    /// 1-based line on which the problem starts.
    public var line: Int
    public var kind: Kind

    public init(line: Int, kind: Kind) {
        self.line = line
        self.kind = kind
    }

    public var description: String {
        switch kind {
        case .unterminatedQuote: "Line \(line): unterminated quoted field"
        }
    }
}

/// RFC 4180 CSV.
public enum CSV {
    /// Quotes, `""` escapes, embedded commas and newlines, CRLF or LF. A trailing newline does not
    /// start another row; an empty line in the middle is a row with one empty field.
    public static func parse(_ text: String) throws -> [[String]] {
        try records(text).map(\.fields)
    }

    /// Quotes a field only when it contains a comma, quote, CR or LF. LF line endings and a
    /// trailing newline.
    public static func serialize(_ rows: [[String]]) -> String {
        var out = ""
        for row in rows {
            out += row.map(escape).joined(separator: ",")
            out += "\n"
        }
        return out
    }

    static func escape(_ field: String) -> String {
        let needsQuotes = field.utf8.contains { $0 == comma || $0 == quote || $0 == lf || $0 == cr }
        guard needsQuotes else { return field }
        return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    struct Record: Hashable {
        /// 1-based line on which the record starts. Differs from the record index once a quoted
        /// field has spanned lines.
        var line: Int
        var fields: [String]
    }

    private static let comma = UInt8(ascii: ",")
    private static let quote = UInt8(ascii: "\"")
    private static let lf = UInt8(ascii: "\n")
    private static let cr = UInt8(ascii: "\r")

    /// Works on UTF-8 bytes: every delimiter is ASCII, so it can never appear inside a multi-byte
    /// scalar. Lenient where nothing is lost: a quote inside an unquoted field, or text after a
    /// closing quote, is kept as written. A lone CR counts as a line break.
    static func records(_ text: String) throws -> [Record] {
        let bytes = Array(text.utf8)
        var records: [Record] = []
        var fields: [String] = []
        var field: [UInt8] = []
        var line = 1
        var recordLine = 1
        var inQuotes = false
        var quoteLine = 1
        var atRecordStart = true
        var i = 0

        func endField() {
            fields.append(String(decoding: field, as: UTF8.self))
            field.removeAll(keepingCapacity: true)
        }
        func endRecord() {
            endField()
            records.append(Record(line: recordLine, fields: fields))
            fields.removeAll(keepingCapacity: true)
            atRecordStart = true
        }

        while i < bytes.count {
            let b = bytes[i]
            if atRecordStart {
                recordLine = line
                atRecordStart = false
            }
            if inQuotes {
                if b == quote {
                    if i + 1 < bytes.count, bytes[i + 1] == quote {
                        field.append(quote)
                        i += 2
                        continue
                    }
                    inQuotes = false
                } else {
                    if b == lf || (b == cr && (i + 1 == bytes.count || bytes[i + 1] != lf)) { line += 1 }
                    field.append(b)
                }
                i += 1
                continue
            }
            switch b {
            case comma:
                endField()
            case quote where field.isEmpty:
                inQuotes = true
                quoteLine = line
            case lf:
                endRecord()
                line += 1
            case cr:
                endRecord()
                if i + 1 < bytes.count, bytes[i + 1] == lf { i += 1 }
                line += 1
            default:
                field.append(b)
            }
            i += 1
        }
        if inQuotes { throw CSVError(line: quoteLine, kind: .unterminatedQuote) }
        if !atRecordStart { endRecord() }
        return records
    }
}

extension Data {
    /// The bytes as UTF-8 text with a leading byte order mark removed, or nil if they are not UTF-8.
    var utf8TextDroppingBOM: String? {
        var body = self[...]
        if body.starts(with: [0xEF, 0xBB, 0xBF]) { body = body.dropFirst(3) }
        return String(data: Data(body), encoding: .utf8)
    }
}
