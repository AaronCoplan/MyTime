import SwiftUI

extension SnapshotCatalog {
    static var panel: [SnapshotScreen] {
        [
            SnapshotScreen("panel-running") { $0.wrap(PanelView()) },
            SnapshotScreen("panel-idle", prepare: { context in
                try await context.store.stopAllTimers(at: context.model.now())
            }) { $0.wrap(PanelView()) },
        ]
    }
}
