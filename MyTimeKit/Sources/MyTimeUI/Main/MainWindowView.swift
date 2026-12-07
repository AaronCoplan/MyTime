import MyTimeCore
import SwiftUI

/// The main window: a sidebar and one of History, Reports or Types.
public struct MainWindowView: View {
    @Environment(AppModel.self) private var model
    @Environment(Navigation.self) private var navigation

    public init() {}

    public var body: some View {
        @Bindable var navigation = navigation
        HStack(spacing: 0) {
            Sidebar()
                .frame(width: 224)
            Rectangle().fill(Theme.hairline).frame(width: 1)
            Group {
                switch navigation.section {
                case .history: HistoryView()
                case .reports: ReportsView()
                case .types: TypesView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Theme.windowBackground)
        }
        .frame(minWidth: 820, minHeight: 520)
        .sheet(item: $navigation.importFile) { file in
            ImportSheet(file: file)
        }
        .alert(item: windowAlert) { alert in
            Alert(title: Text(alert.title), message: Text(alert.message), dismissButton: .default(Text("OK")))
        }
    }

    /// The failure the app shell has put in this window, if any.
    private var windowAlert: Binding<AppAlert?> {
        Binding {
            model.shownAlert.flatMap { $0.inMainWindow ? $0.alert : nil }
        } set: { newValue in
            if newValue == nil, model.shownAlert?.inMainWindow == true { model.alertDismissed() }
        }
    }
}

struct Sidebar: View {
    @Environment(AppModel.self) private var model
    @Environment(Navigation.self) private var navigation
    @Environment(AppActions.self) private var actions

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("MyTime")
                .font(.system(size: 15, weight: .bold))
                .padding(.horizontal, 10)
                .padding(.bottom, 12)
            ForEach(Navigation.Section.allCases) { section in
                SidebarButton(title: section.title, isSelected: navigation.section == section) {
                    navigation.section = section
                }
            }
            Rectangle().fill(Theme.hairline).frame(height: 1).padding(10)
            SidebarButton(title: "Import…", isSelected: false) { actions.chooseImportFile() }
            SidebarButton(title: "Settings…", isSelected: false) { actions.openSettings() }
            if !model.running.isEmpty {
                RunningNow()
                    .padding(.top, 20)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 20)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Theme.sidebar)
    }
}

private struct SidebarButton: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 14, weight: isSelected ? .semibold : .regular))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(isSelected ? Theme.sidebarSelection : Color.clear, in: RoundedRectangle(cornerRadius: 8))
                .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// The timers running right now, ticking, at the foot of the sidebar.
private struct RunningNow: View {
    @Environment(AppModel.self) private var model
    @Environment(\.isOnScreen) private var isOnScreen

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Rectangle().fill(Theme.hairline).frame(height: 1)
            SectionLabel("Running now")
                .padding(.top, 4)
            TimelineView(EverySecond(isActive: isOnScreen)) { _ in
                let now = model.now()
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(model.displayTypes.filter { model.runningEntry(for: $0.id) != nil }) { type in
                        HStack(spacing: 8) {
                            TypeDot(type.colorHex, size: 9)
                            Text(type.name).lineLimit(1)
                            Spacer(minLength: 4)
                            Text(DurationFormat.clock(Int(model.runningEntry(for: type.id)?.interval(now: now).duration ?? 0)))
                                .monospacedDigit()
                        }
                        .font(.system(size: 13))
                    }
                }
            }
        }
        .padding(.horizontal, 10)
    }
}
