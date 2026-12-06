import SwiftUI

extension SnapshotCatalog {
    static var history: [SnapshotScreen] {
        [
            SnapshotScreen("history", size: CGSize(width: 1280, height: 800), prepare: { $0.navigation.section = .history }) {
                $0.wrap(MainWindowView())
            },
        ]
    }
}
