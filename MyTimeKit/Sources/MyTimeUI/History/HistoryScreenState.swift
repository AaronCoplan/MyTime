import Foundation
import MyTimeCore
import Observation
import SwiftUI

/// History's own state: the loaded week, the filter and the open editor. The selected week itself
/// lives in `Navigation.historyDate` so other screens can send the user to one.
@MainActor
@Observable
final class HistoryScreenState {
    var filter = HistoryFilter()
    var editor: EntryDraft?
    var isSaving = false
    var isWeekPickerShown = false

    /// The week the loaded entries belong to; nil until the first load finishes.
    private(set) var loadedWeek: DateInterval?
    /// Every entry overlapping `loadedWeek`, whatever the filter.
    private(set) var entries: [Entry] = []
    /// For an empty week: where "Go to latest entries" leads, or nil when there is nowhere to go.
    private(set) var latestEntryDate: Date?

    init() {}

    func load(model: AppModel, week: DateInterval) async {
        let filter = self.filter
        let types = model.types
        let result = await model.attempt { store -> (entries: [Entry], latest: Date?) in
            let entries = try await store.entries(overlapping: week)
            let byID = Dictionary(types.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            guard !entries.contains(where: { filter.includes($0, types: byID) }) else { return (entries, nil) }
            // Only an empty week pays for this; it reads every entry outside the week once.
            let before = try await store.entries(overlapping: DateInterval(start: .distantPast, end: week.start))
            let after = try await store.entries(overlapping: DateInterval(start: week.end, end: .distantFuture))
            let candidates = (before + after).filter { filter.includes($0, types: byID) }
            return (entries, HistoryGrouping.latestEntryDate(outside: week, candidates: candidates))
        }
        guard let result, !Task.isCancelled else { return }
        entries = result.entries
        latestEntryDate = result.latest
        loadedWeek = week
        // The entry being edited may have been deleted or moved elsewhere in the meantime.
        if let original = editor?.original, !result.entries.contains(where: { $0.id == original.id }) {
            editor = nil
        }
    }
}

extension EnvironmentValues {
    /// Lets the screenshot catalog hand History a state it has prepared (an editor open, a filter).
    /// The app leaves it nil and History keeps its own.
    @Entry var historyScreenState: HistoryScreenState? = nil
}
