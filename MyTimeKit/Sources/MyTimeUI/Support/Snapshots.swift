import AppKit
import MyTimeCore
import SwiftUI

/// Everything a screen needs, built on a throwaway in-memory database filled with sample data.
@MainActor
public final class SnapshotContext {
    public let store: Store
    public let model: AppModel
    public let settings: AppSettings
    public let navigation = Navigation()
    public let actions = AppActions()
    /// A scratch folder for screens that need a file on disk.
    public let scratch: URL

    public init(calendar: Calendar, now: Date) async throws {
        store = try Store(location: .inMemory)
        try await SampleData.seed(store, calendar: calendar, now: now)
        model = AppModel(store: store, calendar: calendar, clock: { now })
        let suite = "MyTimeSnapshots-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defaults.removePersistentDomain(forName: suite)
        settings = AppSettings(defaults: defaults)
        scratch = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        await model.reload()
    }

    public func wrap(_ view: some View) -> AnyView {
        AnyView(view.appEnvironment(model: model, settings: settings, navigation: navigation, actions: actions))
    }
}

/// One screen in one state, for the screenshot tool.
@MainActor
public struct SnapshotScreen {
    public let name: String
    /// `nil` lets the view pick its own size.
    public let size: CGSize?
    /// Puts the sample data and navigation into the state this screenshot shows.
    public let prepare: @MainActor (SnapshotContext) async throws -> Void
    public let view: @MainActor (SnapshotContext) -> AnyView

    public init(_ name: String, size: CGSize? = nil,
                prepare: @escaping @MainActor (SnapshotContext) async throws -> Void = { _ in },
                view: @escaping @MainActor (SnapshotContext) -> AnyView) {
        self.name = name
        self.size = size
        self.prepare = prepare
        self.view = view
    }
}

/// Every screenshot the tool produces. Add an entry here for each new screen or state.
@MainActor
public enum SnapshotCatalog {
    public static var screens: [SnapshotScreen] {
        [
            SnapshotScreen("panel-running") { $0.wrap(PanelView()) },
            SnapshotScreen("panel-idle", prepare: { context in
                try await context.store.stopAllTimers(at: context.model.now())
            }) { $0.wrap(PanelView()) },
            SnapshotScreen("history", size: CGSize(width: 1280, height: 800), prepare: { $0.navigation.section = .history }) {
                $0.wrap(MainWindowView())
            },
            SnapshotScreen("reports", size: CGSize(width: 1280, height: 900), prepare: { $0.navigation.section = .reports }) {
                $0.wrap(MainWindowView())
            },
            SnapshotScreen("types", size: CGSize(width: 1280, height: 700), prepare: { $0.navigation.section = .types }) {
                $0.wrap(MainWindowView())
            },
            SnapshotScreen("settings") { $0.wrap(SettingsView()) },
        ]
    }
}

/// Draws a SwiftUI view into a PNG without showing it on screen.
@MainActor
public enum SnapshotRenderer {
    public struct RenderError: Error {}

    public static func render(_ view: AnyView, size: CGSize?, dark: Bool, to url: URL) async throws {
        let host = NSHostingView(rootView: AnyView(view.background(Color(nsColor: .windowBackgroundColor))))
        let initial = size ?? host.fittingSize
        // Far off screen: the window has to exist for SwiftUI to run tasks and lay out, but nobody should see it.
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -30_000, y: -30_000), size: initial),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }

        // Let `.task` loads finish and the layout settle before measuring.
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(400))
        if size == nil {
            window.setContentSize(host.fittingSize)
        }
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(150))

        let bounds = host.bounds
        guard bounds.width > 0, bounds.height > 0,
              let bitmap = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(bounds.width * 2), pixelsHigh: Int(bounds.height * 2),
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { throw RenderError() }
        bitmap.size = bounds.size
        host.cacheDisplay(in: bounds, to: bitmap)
        guard let png = bitmap.representation(using: .png, properties: [:]) else { throw RenderError() }
        try png.write(to: url)
    }
}
