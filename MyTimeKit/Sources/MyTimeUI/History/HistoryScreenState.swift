import Foundation
import MyTimeCore
import Observation
import SwiftUI

/// History's own state: the loaded week, the filter and the open editor, and the writes the
/// editor makes. The selected week itself lives in `Navigation.historyDate` so other screens can
/// send the user to one.
@MainActor
@Observable
final class HistoryScreenState {
    /// Changing the filter closes the editor: the entry being edited may no longer be listed.
    var filter = HistoryFilter() {
        didSet { if filter != oldValue { editor = nil } }
    }
    var editor: EntryDraft?

    /// The open editor's draft, for the editor view to read and write; nil when no editor is open.
    /// SwiftUI asks a view for its bindings once more while removing it, so this must still answer
    /// after the draft is cleared (on save, cancel and delete): it then returns the last draft and
    /// drops writes. `Binding($state.editor)` force-unwraps at that moment and crashed the app.
    var editorBinding: Binding<EntryDraft>? {
        guard let current = editor else { return nil }
        return Binding(
            get: { [weak self] in self?.editor ?? current },
            set: { [weak self] draft in
                if self?.editor != nil { self?.editor = draft }
            })
    }
    /// A save or delete is in flight; the editor's buttons wait for it.
    private(set) var isSaving = false
    var isWeekPickerShown = false

    /// The week the loaded entries belong to; nil until a load succeeds.
    private(set) var loadedWeek: DateInterval?
    /// Every entry overlapping `loadedWeek`, whatever the filter.
    private(set) var entries: [Entry] = []
    /// For an empty week: where "Go to latest entries" leads, or nil when there is nowhere to go.
    private(set) var latestEntryDate: Date?

    init() {}

    // MARK: Loading

    func load(model: AppModel, week: DateInterval) async {
        // A filter on a type deleted elsewhere would match nothing, forever.
        if model.isLoaded, let typeID = filter.typeID, model.type(typeID) == nil { filter = HistoryFilter() }
        let filter = self.filter
        let types = model.types
        let calendar = model.calendar
        let now = model.now()
        let result = await model.attempt { store -> (entries: [Entry], latest: Date?) in
            let entries = try await store.entries(overlapping: week)
            // The same rule the sections use, so "empty" means "shows nothing", even for a future
            // week that a running timer technically overlaps.
            let shown = HistoryGrouping.days(entries: entries, types: types, filter: filter, week: week,
                                             calendar: calendar, now: now)
            guard shown.isEmpty else { return (entries, nil) }
            let latest = try await HistoryGrouping.latestEntryDate(in: store, outside: week, filter: filter, types: types)
            return (entries, latest)
        }
        guard !Task.isCancelled else { return }
        guard let result else {
            // Showing the previous week's entries under this week's label would be wrong; the alert says why.
            entries = []
            loadedWeek = nil
            latestEntryDate = nil
            return
        }
        entries = result.entries
        latestEntryDate = result.latest
        loadedWeek = week
        refreshEditor()
    }

    /// The entry being edited may have changed or gone while the editor was open (a timer stopped
    /// from the panel, a delete elsewhere). Saving a stale copy would undo that change.
    private func refreshEditor() {
        guard let original = editor?.original else { return }
        if let fresh = entries.first(where: { $0.id == original.id }) {
            if fresh != original { editor = editor?.rebased(onto: fresh) }
        } else {
            editor = nil
        }
    }

    // MARK: Writing

    /// Saves the open editor. Returns where the saved entry starts, or nil when nothing was saved
    /// (invalid, already saving, or the store refused it; the editor then stays open as it was and
    /// `model.alert` explains).
    @discardableResult
    func save(model: AppModel) async -> Date? {
        guard let draft = editor, draft.canSave(now: model.now()), !isSaving else { return nil }
        isSaving = true
        defer { isSaving = false }
        let savedStart: Date?
        if let entry = draft.updatedEntry() {
            savedStart = await model.attempt { try await $0.updateEntry(entry) }.map { entry.start }
        } else {
            let comment = draft.trimmedComment
            savedStart = await model.attempt {
                try await $0.createEntry(typeID: draft.typeID, start: draft.start, end: draft.end, comment: comment)
            }?.start
        }
        guard let savedStart else { return nil }
        if let current = editor, current.hasSameTarget(as: draft) { editor = nil }
        return savedStart
    }

    /// Deletes the entry being edited. Returns whether it was deleted.
    @discardableResult
    func deleteEditedEntry(model: AppModel) async -> Bool {
        guard let id = editor?.original?.id, !isSaving else { return false }
        isSaving = true
        defer { isSaving = false }
        guard await model.attempt({ try await $0.deleteEntry(id: id) }) != nil else { return false }
        if editor?.original?.id == id { editor = nil }
        return true
    }
}

extension EnvironmentValues {
    /// Lets the screenshot catalog hand History a state it has prepared (an editor open, a filter).
    /// The app leaves it nil and History keeps its own.
    @Entry var historyScreenState: HistoryScreenState? = nil
}
