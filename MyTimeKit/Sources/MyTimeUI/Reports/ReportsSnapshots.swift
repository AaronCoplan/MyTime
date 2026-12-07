import Foundation
import SwiftUI

extension SnapshotCatalog {
    static var reports: [SnapshotScreen] {
        [
            SnapshotScreen("reports", size: CGSize(width: 1280, height: 900), prepare: { $0.navigation.section = .reports }) {
                $0.wrap(MainWindowView())
            },
            reportsScreen("reports-last-week", .week, daysBack: 7),
            reportsScreen("reports-day", .day, daysBack: 0),
            reportsScreen("reports-month", .month, daysBack: 0),
            reportsScreen("reports-year", .year, daysBack: 0),
            reportsScreen("reports-all", .all, daysBack: 0),
            // A week with nothing in it: the sample data has no entries in early 2025.
            reportsScreen("reports-empty", .week, daysBack: 650),
            // The smallest the main window gets.
            reportsScreen("reports-narrow", .month, daysBack: 0, size: CGSize(width: 820, height: 1000)),
        ]
    }

    private static func reportsScreen(_ name: String, _ range: ReportRange, daysBack: Int,
                                      size: CGSize = CGSize(width: 1280, height: 900)) -> SnapshotScreen {
        SnapshotScreen(name, size: size, prepare: { $0.navigation.section = .reports }) {
            let now = $0.model.now()
            let anchor = $0.model.calendar.date(byAdding: .day, value: -daysBack, to: now) ?? now
            return $0.wrap(MainWindowView().environment(\.reportsInitialPeriod, ReportPeriod(range: range, anchor: anchor)))
        }
    }
}
