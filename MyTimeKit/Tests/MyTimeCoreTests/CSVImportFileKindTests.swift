import Foundation
import Testing
@testable import MyTimeCore

@Suite struct CSVImportFileKindTests {
    @Test func detectsMyTimeHeader() {
        let header = MyTimeCSV.header.joined(separator: ",") + "\n"
        #expect(detectImportFileKind(Data(header.utf8)) == .myTime)
        #expect(detectImportFileKind(Data([0xEF, 0xBB, 0xBF]) + Data(header.utf8)) == .myTime)
        #expect(detectImportFileKind(Data(MyTimeCSV.encode(entries: [], types: [], timeZone: .gmt, now: .now).utf8)) == .myTime)
    }

    @Test func detectsATimeLoggerHeader() {
        let bom = Data([0xEF, 0xBB, 0xBF])
        #expect(detectImportFileKind(bom + Data("Activity type,Duration,From,To,Comment,Tags\nWork,01:00:00,2024-01-01,2024-01-01,,\n".utf8)) == .aTimeLogger)
        #expect(detectImportFileKind(Data("Activity type,Duration,From,To\r\n".utf8)) == .aTimeLogger)
        // The importer skips blank lines before the header, so detection does too.
        #expect(detectImportFileKind(bom + Data("\r\n\nActivity type,Duration,From,To\n".utf8)) == .aTimeLogger)
    }

    @Test func rejectsAnythingElse() {
        #expect(detectImportFileKind(Data()) == .unknown)
        #expect(detectImportFileKind(Data("name,age\nx,1\n".utf8)) == .unknown)
        #expect(detectImportFileKind(Data("id,type,parent\n".utf8)) == .unknown)
        #expect(detectImportFileKind(Data([0xFF, 0xFE, 0x00])) == .unknown)
    }
}
