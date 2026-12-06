import SwiftUI

extension SnapshotCatalog {
    static var settings: [SnapshotScreen] {
        [
            SnapshotScreen("settings") { $0.wrap(SettingsView()) },
        ]
    }
}
