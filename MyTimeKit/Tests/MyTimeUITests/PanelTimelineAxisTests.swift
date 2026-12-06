import CoreGraphics
import Testing
@testable import MyTimeUI

/// The panel's timeline bar is about 150 points wide, narrow enough for hour labels to collide.
@Suite struct PanelTimelineAxisTests {
    @Test func labelsCenterOnTheirHourButStayInsideTheBar() {
        #expect(DayTimeline.axisLabelMinX(x: 0, width: 22, barWidth: 148) == 0)
        #expect(DayTimeline.axisLabelMinX(x: 148, width: 24, barWidth: 148) == 124)
        #expect(DayTimeline.axisLabelMinX(x: 60, width: 20, barWidth: 148) == 50)
        // An 11-hour window labelled every two hours: the last mark is short of the end and stays centered.
        #expect(DayTimeline.axisLabelMinX(x: 134.5, width: 24, barWidth: 148) == 122.5)
    }

    @Test func keepsEveryLabelWhenThereIsRoom() {
        let xs: [CGFloat] = [0, 100, 200, 300]
        let widths: [CGFloat] = [22, 10, 25, 24]
        #expect(DayTimeline.uncrowdedAxisLabels(xs: xs, widths: widths, barWidth: 300) == [0, 1, 2, 3])
    }

    @Test func dropsMiddleLabelsThatCrowdTheirNeighbours() {
        // 8 AM to 6 PM every two hours over 148 points: "10" crowds "8 AM" and "4" crowds "6 PM".
        let xs: [CGFloat] = (0...5).map { CGFloat($0) * 148 / 5 }
        let widths: [CGFloat] = [22, 11, 26, 6, 6, 25]
        #expect(DayTimeline.uncrowdedAxisLabels(xs: xs, widths: widths, barWidth: 148) == [0, 2, 3, 5])
    }

    @Test func alwaysKeepsTheEnds() {
        #expect(DayTimeline.uncrowdedAxisLabels(xs: [0, 10, 20], widths: [22, 10, 22], barWidth: 20) == [0, 2])
        #expect(DayTimeline.uncrowdedAxisLabels(xs: [0, 20], widths: [22, 22], barWidth: 20) == [0, 1])
        #expect(DayTimeline.uncrowdedAxisLabels(xs: [], widths: [], barWidth: 20).isEmpty)
    }
}
