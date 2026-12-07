import Foundation
import Testing
@testable import MyTimeCore

@Suite struct CSVTests {
    @Test func parsesPlainRows() throws {
        #expect(try CSV.parse("a,b,c\n1,2,3\n") == [["a", "b", "c"], ["1", "2", "3"]])
        #expect(try CSV.parse("a,b") == [["a", "b"]])
        #expect(try CSV.parse("") == [])
        #expect(try CSV.parse("\n") == [[""]])
        #expect(try CSV.parse(",") == [["", ""]])
        #expect(try CSV.parse("a,,\n") == [["a", "", ""]])
    }

    @Test func parsesQuotedFields() throws {
        let text = "\"a,b\",\"say \"\"hi\"\"\",\"line1\nline2\",\"\"\n"
        #expect(try CSV.parse(text) == [["a,b", "say \"hi\"", "line1\nline2", ""]])
        #expect(try CSV.parse("\"\"\"\"") == [["\""]])
        #expect(try CSV.parse("\"caf\u{E9} \u{1F600}\",x") == [["caf\u{E9} \u{1F600}", "x"]])
    }

    @Test func acceptsCRLFAndLoneCR() throws {
        #expect(try CSV.parse("a,b\r\nc,d\r\n") == [["a", "b"], ["c", "d"]])
        #expect(try CSV.parse("a\rb") == [["a"], ["b"]])
        #expect(try CSV.parse("\"x\r\ny\",z\r\n") == [["x\r\ny", "z"]])
    }

    @Test func keepsStrayQuotesLiterally() throws {
        #expect(try CSV.parse("ab\"c,d") == [["ab\"c", "d"]])
        #expect(try CSV.parse("\"ab\"c,d") == [["abc", "d"]])
    }

    @Test func reportsUnterminatedQuoteWithItsLine() {
        #expect(throws: CSVError(line: 2, kind: .unterminatedQuote)) { try CSV.parse("a\n\"open,\nmore\n") }
    }

    @Test func recordsKnowTheLineTheyStartOn() throws {
        let records = try CSV.records("h\n\"two\nlines\"\nnext\r\nlast")
        #expect(records.map(\.line) == [1, 2, 4, 5])
    }

    @Test func serializesQuotingOnlyWhenNeeded() {
        let rows = [["plain", "with,comma", "with \"quote\"", "two\nlines", "cr\r", "", " spaced "]]
        #expect(CSV.serialize(rows)
                == "plain,\"with,comma\",\"with \"\"quote\"\"\",\"two\nlines\",\"cr\r\",, spaced \n")
        #expect(CSV.serialize([]) == "")
        #expect(CSV.serialize([["a"], ["b"]]) == "a\nb\n")
    }

    @Test func serializeThenParseRoundTrips() throws {
        let rows = [
            ["id", "comment", ""],
            ["\"", ",,", "\n\r\n"],
            ["\u{1F600}", "a \"b\" c", " "],
        ]
        #expect(try CSV.parse(CSV.serialize(rows)) == rows)
    }
}
