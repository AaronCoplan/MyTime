import Foundation
import MyTimeCore

/// Work the app does on its own while it runs: the daily database backup and keeping the CSV
/// copy up to date. Placeholder until those are built.
@MainActor
final class BackgroundServices {
    private let model: AppModel
    private let settings: AppSettings
    private let environment: AppEnvironment

    init(model: AppModel, settings: AppSettings, environment: AppEnvironment) {
        self.model = model
        self.settings = settings
        self.environment = environment
    }

    func start() {}
}
