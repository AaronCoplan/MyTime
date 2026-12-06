import SwiftUI

extension SnapshotCatalog {
    static var types: [SnapshotScreen] {
        [
            SnapshotScreen("types", size: CGSize(width: 1280, height: 700), prepare: { $0.navigation.section = .types }) {
                $0.wrap(MainWindowView())
            },
        ]
    }
}
