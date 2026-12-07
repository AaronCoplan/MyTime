import Foundation
import MyTimeCore
import SwiftUI

extension SnapshotCatalog {
    static var history: [SnapshotScreen] {
        let size = CGSize(width: 1280, height: 800)
        // One state per screenshot, handed to History through the environment. Each render
        // prepares a fresh database, so `prepare` sets the state again every time.
        func screen(_ name: String, size: CGSize = size,
                    prepare: @escaping @MainActor (SnapshotContext, HistoryScreenState) async throws -> Void = { _, _ in })
            -> SnapshotScreen {
            let state = HistoryScreenState()
            return SnapshotScreen(name, size: size, prepare: { context in
                context.navigation.section = .history
                state.editor = nil
                state.filter = HistoryFilter()
                try await prepare(context, state)
            }) {
                $0.wrap(MainWindowView().environment(\.historyScreenState, state))
            }
        }

        func day(_ context: SnapshotContext, _ year: Int, _ month: Int, _ day: Int) -> Date? {
            context.model.calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))
        }

        return [
            screen("history"),
            screen("history-editing") { context, state in
                // The second finished coding stretch today, 11:05 to 12:20, as in the mockup.
                let today = context.model.calendar.dateInterval(of: .day, for: context.model.now())!
                let finished = try await context.store.entries(overlapping: today).filter { !$0.isRunning }
                if finished.count > 1 { state.editor = .editing(finished[1], now: context.model.now()) }
            },
            screen("history-editing-running") { context, state in
                let running = try await context.store.runningEntries()
                if let work = running.min(by: { $0.start < $1.start }) {
                    state.editor = .editing(work, now: context.model.now())
                }
            },
            screen("history-adding") { context, state in
                await context.model.reload()
                let types = context.model.displayTypes
                let week = HistoryWeek(calendar: context.model.calendar).week(containing: context.model.now())
                if let first = types.first {
                    state.editor = .new(typeID: first.id, week: week, calendar: context.model.calendar, now: context.model.now())
                }
            },
            screen("history-imported") { context, _ in
                context.navigation.historyDate = day(context, 2024, 11, 13)
            },
            screen("history-empty") { context, _ in
                context.navigation.historyDate = day(context, 2025, 6, 11)
            },
            screen("history-last-week") { context, _ in
                context.navigation.historyDate = day(context, 2026, 12, 1)
            },
            screen("history-filtered") { context, state in
                await context.model.reload()
                state.filter = HistoryFilter(typeID: context.model.displayTypes.first { $0.name == "Coding @ Work" }?.id)
            },
            screen("history-narrow", size: CGSize(width: 820, height: 600)) { context, state in
                let today = context.model.calendar.dateInterval(of: .day, for: context.model.now())!
                let finished = try await context.store.entries(overlapping: today).filter { !$0.isRunning }
                if let last = finished.last { state.editor = .editing(last, now: context.model.now()) }
            },
        ]
    }
}
