import Foundation
import MyTimeCore
import Testing
@testable import MyTimeUI

@Suite struct AlertPlacementTests {
    private let seen = AlertPlacement.MainWindowState(appIsActive: true, isVisible: true, isOnActiveSpace: true,
                                                      isMiniaturized: false, isKey: true, hasAttachedSheet: false)

    @Test func theMainWindowOnlyWhenTheUserIsLookingAtIt() {
        #expect(AlertPlacement.choose(main: seen) == .mainWindow)
    }

    @Test func everythingElseGetsAnAlertOfItsOwn() {
        #expect(AlertPlacement.choose(main: nil) == .ownAlert)
        var state = seen
        state.appIsActive = false
        #expect(AlertPlacement.choose(main: state) == .ownAlert)
        state = seen
        state.isVisible = false
        #expect(AlertPlacement.choose(main: state) == .ownAlert)
        state = seen
        state.isOnActiveSpace = false
        #expect(AlertPlacement.choose(main: state) == .ownAlert)
        state = seen
        state.isMiniaturized = true
        #expect(AlertPlacement.choose(main: state) == .ownAlert)
        state = seen
        state.isKey = false
        #expect(AlertPlacement.choose(main: state) == .ownAlert)
        state = seen
        state.hasAttachedSheet = true
        #expect(AlertPlacement.choose(main: state) == .ownAlert)
    }
}

@MainActor
@Suite struct AlertQueueTests {
    private func model() throws -> AppModel {
        AppModel(store: try Store(location: .inMemory))
    }

    @Test func failuresWaitTheirTurnAndNoneIsLost() throws {
        let model = try model()
        model.report(AppAlert(title: "A", message: "first"))
        #expect(model.showNextAlert(inMainWindow: false)?.title == "A")
        // Two more arrive while the first is on screen.
        model.report(AppAlert(title: "B", message: "second"))
        model.alert = AppAlert(title: "C", message: "third")
        #expect(model.showNextAlert(inMainWindow: false) == nil)
        #expect(model.pendingAlerts.map(\.title) == ["B", "C"])

        model.alertDismissed()
        #expect(model.showNextAlert(inMainWindow: true)?.title == "B")
        #expect(model.shownAlert?.inMainWindow == true)
        model.alertDismissed()
        #expect(model.showNextAlert(inMainWindow: false)?.title == "C")
        model.alertDismissed()
        #expect(model.alert == nil)
        #expect(model.shownAlert == nil)
    }

    @Test func aRepeatOfTheNewestFailureIsNotQueuedTwice() throws {
        let model = try model()
        model.report(AppAlert(title: "A", message: "disk full"))
        model.report(AppAlert(title: "A", message: "disk full"))
        #expect(model.pendingAlerts.count == 1)
        model.showNextAlert(inMainWindow: false)
        model.report(AppAlert(title: "A", message: "disk full"))
        #expect(model.pendingAlerts.isEmpty)
        model.report(AppAlert(title: "A", message: "locked"))
        #expect(model.pendingAlerts.count == 1)
    }

    @Test func settingNilDropsTheOldestWaiting() throws {
        let model = try model()
        model.alert = AppAlert(title: "A", message: "1")
        model.alert = AppAlert(title: "B", message: "2")
        model.alert = nil
        #expect(model.alert?.title == "B")
    }
}
