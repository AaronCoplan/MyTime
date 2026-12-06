import Foundation
import Testing
@testable import MyTimeCore

/// `[a, b)` in seconds from the epoch, to keep the cases readable.
private func span(_ a: TimeInterval, _ b: TimeInterval) -> DateInterval {
    DateInterval(start: Date(timeIntervalSince1970: a), end: Date(timeIntervalSince1970: b))
}

@Suite struct IntervalsTests {
    @Test func unionOfNothingIsEmpty() {
        #expect(Intervals.union([]) == [])
        #expect(Intervals.duration([]) == 0)
    }

    @Test func unionDropsZeroLengthSpans() {
        #expect(Intervals.union([span(5, 5)]) == [])
        #expect(Intervals.union([span(5, 5), span(1, 2)]) == [span(1, 2)])
    }

    @Test func unionMergesTouchingSpans() {
        #expect(Intervals.union([span(10, 20), span(0, 10)]) == [span(0, 20)])
        #expect(Intervals.duration([span(10, 20), span(0, 10)]) == 20)
    }

    @Test func unionKeepsSeparateSpansApartAndSorted() {
        #expect(Intervals.union([span(30, 40), span(0, 10)]) == [span(0, 10), span(30, 40)])
    }

    @Test func unionOfNestedSpansIsTheOuterOne() {
        #expect(Intervals.union([span(0, 100), span(10, 20), span(30, 40)]) == [span(0, 100)])
        #expect(Intervals.union([span(10, 20), span(0, 100)]) == [span(0, 100)])
    }

    @Test func unionOfIdenticalSpansCountsOnce() {
        #expect(Intervals.union([span(0, 10), span(0, 10), span(0, 10)]) == [span(0, 10)])
        #expect(Intervals.duration([span(0, 10), span(0, 10)]) == 10)
    }

    @Test func unionChainsPartialOverlaps() {
        #expect(Intervals.union([span(0, 10), span(5, 15), span(12, 30), span(40, 50)])
                == [span(0, 30), span(40, 50)])
        #expect(Intervals.duration([span(0, 10), span(5, 15), span(12, 30), span(40, 50)]) == 40)
    }

    @Test func clipCutsToRangeAndDropsWhatFallsOutside() {
        let range = span(10, 20)
        #expect(Intervals.clip([span(0, 15), span(12, 18), span(18, 30), span(0, 5), span(20, 25)], to: range)
                == [span(10, 15), span(12, 18), span(18, 20)])
        // Touching the range edge from outside leaves nothing.
        #expect(Intervals.clip([span(0, 10)], to: range) == [])
        #expect(Intervals.clip([span(0, 100)], to: range) == [range])
        #expect(Intervals.clip([], to: range) == [])
    }

    @Test func subtractWithEmptySides() {
        #expect(Intervals.subtract([], [span(0, 10)]) == [])
        #expect(Intervals.subtract([span(0, 10)], []) == [span(0, 10)])
    }

    @Test func subtractIdenticalLeavesNothing() {
        #expect(Intervals.subtract([span(0, 10)], [span(0, 10)]) == [])
    }

    @Test func subtractTouchingRemovesNothing() {
        #expect(Intervals.subtract([span(10, 20)], [span(0, 10), span(20, 30)]) == [span(10, 20)])
    }

    @Test func subtractNestedSplitsInTwo() {
        #expect(Intervals.subtract([span(0, 100)], [span(10, 20)]) == [span(0, 10), span(20, 100)])
        #expect(Intervals.subtract([span(10, 20)], [span(0, 100)]) == [])
    }

    @Test func subtractPartialOverlapsTrimEnds() {
        #expect(Intervals.subtract([span(10, 20)], [span(5, 12)]) == [span(12, 20)])
        #expect(Intervals.subtract([span(10, 20)], [span(18, 25)]) == [span(10, 18)])
    }

    @Test func subtractOneSpanAcrossSeveral() {
        // One removed span reaching across two kept spans must cut both.
        #expect(Intervals.subtract([span(0, 10), span(20, 30)], [span(5, 25)]) == [span(0, 5), span(25, 30)])
        #expect(Intervals.subtract([span(0, 50)], [span(10, 20), span(15, 30), span(40, 45)])
                == [span(0, 10), span(30, 40), span(45, 50)])
    }

    @Test func subtractUnionsItsInputs() {
        #expect(Intervals.subtract([span(0, 10), span(5, 20)], [span(8, 9), span(8, 9)])
                == [span(0, 8), span(9, 20)])
    }
}
