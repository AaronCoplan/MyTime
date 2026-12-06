import SwiftUI

extension SnapshotCatalog {
    static var reports: [SnapshotScreen] {
        [
            SnapshotScreen("reports", size: CGSize(width: 1280, height: 900), prepare: { $0.navigation.section = .reports }) {
                $0.wrap(MainWindowView())
            },
        ]
    }
}
