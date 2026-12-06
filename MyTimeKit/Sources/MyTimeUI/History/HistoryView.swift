import MyTimeCore
import SwiftUI

/// Past entries, a week at a time, newest day first, with an inline editor to correct them.
public struct HistoryView: View {
    @Environment(AppModel.self) private var model
    @Environment(Navigation.self) private var navigation
    @Environment(\.historyScreenState) private var injectedState
    @State private var ownState = HistoryScreenState()

    public init() {}

    private var state: HistoryScreenState { injectedState ?? ownState }
    private var weeks: HistoryWeek { HistoryWeek(calendar: model.calendar) }
    private var selectedWeek: DateInterval { weeks.week(containing: navigation.historyDate ?? model.now()) }

    public var body: some View {
        let week = selectedWeek
        VStack(alignment: .leading, spacing: 0) {
            HistoryHeader(state: state, week: week, onAdd: beginAdding, onGoTo: goToWeek(containing:))
                .padding(.horizontal, HistoryStyle.pagePadding)
                .padding(.top, 24)
                .padding(.bottom, 20)
            ScrollView(.vertical) {
                content
                    .padding(.horizontal, HistoryStyle.pagePadding)
                    .padding(.bottom, 40)
            }
        }
        .task(id: LoadKey(week: week, filter: state.filter, revision: model.revision)) {
            await state.load(model: model, week: week)
        }
    }

    private struct LoadKey: Equatable {
        var week: DateInterval
        var filter: HistoryFilter
        var revision: Int
    }

    @ViewBuilder private var content: some View {
        if let week = state.loadedWeek {
            let now = model.now()
            let days = HistoryGrouping.days(entries: state.entries, types: model.types, filter: state.filter,
                                            week: week, calendar: model.calendar, now: now)
            VStack(alignment: .leading, spacing: 28) {
                if state.editor?.isNew == true {
                    newEntryEditor
                }
                if days.isEmpty {
                    emptyWeek
                } else {
                    ForEach(days) { day in
                        HistoryDaySection(day: day, entries: state.entries, filter: state.filter, state: state,
                                          onSave: save, onDelete: delete)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }

    @ViewBuilder private var newEntryEditor: some View {
        @Bindable var state = state
        if let draft = Binding($state.editor) {
            VStack(alignment: .leading, spacing: 10) {
                Text("New entry")
                    .font(.system(size: 16, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                HistoryEntryEditor(draft: draft, isSaving: state.isSaving,
                                   onSave: { save(draft.wrappedValue) },
                                   onCancel: { state.editor = nil },
                                   onDelete: {})
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.hairline))
                    .historyScrollsSideways()
            }
        }
    }

    private var emptyWeek: some View {
        VStack(spacing: 14) {
            Text("No entries this week")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.secondaryText)
            if let target = state.latestEntryDate {
                Button("Go to latest entries") { goToWeek(containing: target) }
                    .buttonStyle(HistorySecondaryButtonStyle())
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 80)
    }

    // MARK: Actions

    private func goToWeek(containing date: Date) {
        state.editor = nil
        navigation.historyDate = weeks.navigationDate(for: date, now: model.now())
    }

    private func beginAdding() {
        let typeID = state.filter.typeID.flatMap { id in model.displayTypes.first { $0.id == id }?.id }
            ?? model.displayTypes.first?.id
        guard let typeID else { return }
        state.editor = .new(typeID: typeID, week: selectedWeek, calendar: model.calendar, now: model.now())
    }

    private func save(_ draft: EntryDraft) {
        guard draft.canSave(now: model.now()), !state.isSaving else { return }
        let state = state
        state.isSaving = true
        Task {
            defer { state.isSaving = false }
            let savedStart: Date?
            if let entry = draft.updatedEntry() {
                savedStart = await model.attempt { try await $0.updateEntry(entry) }.map { entry.start }
            } else {
                let comment = draft.trimmedComment
                savedStart = await model.attempt {
                    try await $0.createEntry(typeID: draft.typeID, start: draft.start, end: draft.end, comment: comment)
                }?.start
            }
            // A failed write leaves the editor open with the user's values; the alert says why.
            guard let savedStart, state.editor?.target == draft.target else { return }
            state.editor = nil
            if !selectedWeek.contains(savedStart) || savedStart == selectedWeek.end {
                goToWeek(containing: savedStart)
            }
        }
    }

    private func delete(_ draft: EntryDraft) {
        guard let id = draft.original?.id else { return }
        let state = state
        Task {
            guard await model.attempt({ try await $0.deleteEntry(id: id) }) != nil else { return }
            if state.editor?.original?.id == id { state.editor = nil }
        }
    }
}

/// Title, week navigator, type filter and "Add entry".
private struct HistoryHeader: View {
    @Environment(AppModel.self) private var model
    @Environment(Navigation.self) private var navigation
    let state: HistoryScreenState
    let week: DateInterval
    let onAdd: () -> Void
    let onGoTo: (Date) -> Void

    var body: some View {
        // In a narrow window the controls move under the title instead of squeezing it.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                title
                Spacer(minLength: 12)
                controls
            }
            VStack(alignment: .leading, spacing: 12) {
                title
                controls
            }
        }
    }

    private var title: some View {
        Text("History")
            .font(.system(size: 26, weight: .bold))
            .lineLimit(1)
            .fixedSize()
            .accessibilityAddTraits(.isHeader)
    }

    private var controls: some View {
        @Bindable var state = state
        let weeks = HistoryWeek(calendar: model.calendar)
        let now = model.now()
        return HStack(spacing: 12) {
            HStack(spacing: 0) {
                Button { onGoTo(weeks.week(-1, from: week).start) } label: {
                    Image(systemName: "chevron.left").frame(width: 36, height: 34).contentShape(Rectangle())
                }
                .accessibilityLabel("Previous week")
                divider
                Button { state.isWeekPickerShown = true } label: {
                    Text(weeks.label(for: week, now: now))
                        .monospacedDigit()
                        .padding(.horizontal, 12)
                        .frame(minWidth: 120, minHeight: 34)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Week: \(weeks.label(for: week, now: now))")
                .accessibilityHint("Choose a week")
                .popover(isPresented: $state.isWeekPickerShown, arrowEdge: .bottom) {
                    weekPicker(weeks: weeks, now: now)
                }
                divider
                Button { onGoTo(weeks.week(1, from: week).start) } label: {
                    Image(systemName: "chevron.right").frame(width: 36, height: 34).contentShape(Rectangle())
                }
                .accessibilityLabel("Next week")
                .disabled(weeks.isCurrent(week, now: now))
            }
            .buttonStyle(.plain)
            .font(.system(size: 13))
            .background(Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.controlBorder))
            .fixedSize()

            Picker("Type", selection: $state.filter.typeID) {
                Text("All types").tag(UUID?.none)
                Divider()
                ForEach(model.types.orderedForDisplay(includeArchived: true)) { type in
                    Text(type.name).tag(UUID?.some(type.id))
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .fixedSize()
            .accessibilityLabel("Type filter")

            Button("Add entry", action: onAdd)
                .buttonStyle(HistoryPrimaryButtonStyle())
                .fixedSize()
                .disabled(model.displayTypes.isEmpty)
        }
        .fixedSize()
    }

    private var divider: some View {
        Rectangle().fill(Theme.controlBorder).frame(width: 1, height: 34)
    }

    private func weekPicker(weeks: HistoryWeek, now: Date) -> some View {
        VStack(spacing: 10) {
            DatePicker("Week", selection: Binding(get: { week.start }, set: { date in
                state.isWeekPickerShown = false
                onGoTo(date)
            }), displayedComponents: .date)
            .labelsHidden()
            .datePickerStyle(.graphical)
            Button("This week") {
                state.isWeekPickerShown = false
                onGoTo(now)
            }
            .disabled(weeks.isCurrent(week, now: now))
        }
        .padding(12)
    }
}
