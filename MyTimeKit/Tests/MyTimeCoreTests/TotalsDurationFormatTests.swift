import Testing
@testable import MyTimeCore

@Suite struct TotalsDurationFormatTests {
    @Test func clock() {
        #expect(DurationFormat.clock(0) == "0:00:00")
        #expect(DurationFormat.clock(59) == "0:00:59")
        #expect(DurationFormat.clock(6 * 3600 + 12 * 60 + 40) == "6:12:40")
        #expect(DurationFormat.clock(123 * 3600 + 5 * 60 + 9) == "123:05:09")
        #expect(DurationFormat.clock(-5) == "0:00:00")
    }

    @Test func hoursMinutes() {
        #expect(DurationFormat.hoursMinutes(6 * 3600 + 12 * 60 + 40) == "6h 12m")
        #expect(DurationFormat.hoursMinutes(47 * 60 + 59) == "47m")
        #expect(DurationFormat.hoursMinutes(6 * 3600) == "6h 00m")
        #expect(DurationFormat.hoursMinutes(60) == "1m")
        #expect(DurationFormat.hoursMinutes(59) == "—")
        #expect(DurationFormat.hoursMinutes(0) == "—")
        #expect(DurationFormat.hoursMinutes(-120) == "—")
        #expect(DurationFormat.hoursMinutes(250 * 3600 + 60) == "250h 01m")
    }

    @Test func menuBar() {
        #expect(DurationFormat.menuBar(6 * 3600 + 12 * 60 + 40) == "6:12")
        #expect(DurationFormat.menuBar(0) == "0:00")
        #expect(DurationFormat.menuBar(9 * 60 + 59) == "0:09")
        #expect(DurationFormat.menuBar(26 * 3600) == "26:00")
    }
}
