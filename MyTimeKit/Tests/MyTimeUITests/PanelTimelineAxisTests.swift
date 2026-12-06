import CoreGraphics
import Testing
@testable import MyTimeUI

/// The panel's timeline bar is about 150 points wide, narrow enough for hour labels to collide.
@Suite struct PanelTimelineAxisTests {
    @Test func keepsEveryLabelWhenThereIsRoom() {
        let xs: [CGFloat] = [0, 100, 200, 300]
        let widths: [CGFloat] = [22, 10, 25, 24]
        #expect(DayTimeline.uncrowdedAxisLabels(xs: xs, widths: widths) == [0, 1, 2, 3])
    }

    @Test func dropsMiddleLabelsThatCrowdTheirNeighbours() {
        // 8 AM to 6 PM every two hours over 148 points: "10" crowds "8 AM" and "4" crowds "6 PM".
        let xs: [CGFloat] = (0...5).map { CGFloat($0) * 148 / 5 }
        let widths: [CGFloat] = [22, 11, 26, 6, 6, 25]
        #expect(DayTimeline.uncrowdedAxisLabels(xs: xs, widths: widths) == [0, 2, 3, 5])
    }

    @Test func alwaysKeepsTheEnds() {
        let xs: [CGFloat] = [0, 10, 20]
        let widths: [CGFloat] = [22, 10, 22]
        #expect(DayTimeline.uncrowdedAxisLabels(xs: xs, widths: widths) == [0, 2])
        #expect(DayTimeline.uncrowdedAxisLabels(xs: [0, 20], widths: [22, 22]) == [0, 1])
        #expect(DayTimeline.uncrowdedAxisLabels(xs: [], widths: []).isEmpty)
    }
}
