import MyTimeCore
import SwiftUI

/// Where types are created, renamed, colored, nested, reordered, archived and merged.
public struct TypesView: View {
    @Environment(AppModel.self) private var model
    @Environment(Navigation.self) private var navigation

    @State private var figures: Figures?
    /// The type whose name field should take focus once it shows, after "Add type".
    @State private var focusRequest: UUID?
    @State private var width: CGFloat = 1000

    /// Room for the list beside the detail; narrower windows stack them.
    /// The list needs about 540 points before a nested type's name fits beside its figures.
    private static let sideBySideWidth: CGFloat = 540 + 24 + 340

    /// Entry counts and all-time totals, which the shared model does not keep.
    struct Figures: Sendable {
        var counts: [UUID: Int]
        var totals: TimeSummary
    }

    public init() {}

    public var body: some View {
        let shown = figures ?? Figures(counts: [:], totals: TimeSummary())
        let active = TypeRows.active(types: model.types, counts: shown.counts, totals: shown.totals)
        let archived = TypeRows.archived(types: model.types, counts: shown.counts, totals: shown.totals)
        let sideBySide = width >= Self.sideBySideWidth
        // One layout whose kind changes, rather than two copies of the views, so resizing across
        // the threshold keeps the detail (and an edit in progress) alive.
        let layout = sideBySide ? AnyLayout(HStackLayout(alignment: .top, spacing: 24))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 24))
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                layout {
                    list(active: active, archived: archived)
                        .frame(maxWidth: .infinity)
                    detail(figures: figures)
                        .frame(width: sideBySide ? 340 : nil)
                        .frame(maxWidth: sideBySide ? nil : .infinity)
                }
                .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
            }
            .padding(.top, 24)
            .padding(.horizontal, 32)
            .padding(.bottom, 40)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .task(id: model.revision) {
            await load()
        }
        .onChange(of: model.revision, initial: true) {
            selectSomethingIfNeeded()
        }
        .onChange(of: navigation.selectedTypeID) { _, id in
            // A focus request belongs to the type just added; once the user moves on, drop it.
            if focusRequest != id { focusRequest = nil }
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Text("Types")
                .font(.system(size: 26, weight: .bold))
            Spacer(minLength: 12)
            Button("Add type") { addType() }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut("n", modifiers: .command)
        }
    }

    private func list(active: [TypeListRow], archived: [TypeListRow]) -> some View {
        TypeList(active: active, archived: archived, selection: navigation.selectedTypeID,
                 select: { navigation.selectedTypeID = $0 },
                 move: move, unarchive: { id in model.perform { try await $0.unarchiveType(id: id) } })
    }

    @ViewBuilder
    private func detail(figures: Figures?) -> some View {
        if let id = navigation.selectedTypeID, let type = model.type(id) {
            TypeDetail(type: type, entryCount: figures.map { $0.counts[id] ?? 0 }, focusRequest: $focusRequest)
                .id(type.id)
        } else {
            Text(model.types.isEmpty ? "Add a type to start tracking" : "Select a type")
                .font(.system(size: 13))
                .foregroundStyle(Theme.secondaryText)
                .frame(maxWidth: .infinity, minHeight: 120)
                .background(Theme.cardTint, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.hairline))
        }
    }

    // MARK: Actions

    private func load() async {
        let types = model.types
        let now = model.now()
        guard let (counts, entries) = await model.attempt({ store in
            (try await store.entryCounts(), try await store.allEntries())
        }), !Task.isCancelled else { return }
        let totals = await Self.allTimeTotals(entries: entries, types: types, now: now)
        guard !Task.isCancelled else { return }
        figures = Figures(counts: counts, totals: totals)
    }

    @concurrent
    private static func allTimeTotals(entries: [Entry], types: [ActivityType], now: Date) async -> TimeSummary {
        guard let first = entries.first?.start else { return TimeSummary() }
        let last = entries.map { $0.end ?? now }.max() ?? now
        return Totals.summary(entries: entries, types: types,
                              in: DateInterval(start: first, end: max(last, now, first)), now: now)
    }

    /// Keeps a selection while there are types, so the detail pane is never empty for no reason.
    private func selectSomethingIfNeeded() {
        guard model.isLoaded else { return }
        if let id = navigation.selectedTypeID, model.type(id) != nil { return }
        // A type just added may not be in a reload that started before it was created.
        if let id = navigation.selectedTypeID, id == focusRequest { return }
        navigation.selectedTypeID = model.displayTypes.first?.id
            ?? model.types.orderedForDisplay(includeArchived: true).first?.id
    }

    /// Creates "New type" (or the next free variant), selects it and puts the cursor in its name.
    private func addType() {
        Task {
            // `model.types` can lag behind a type added a moment ago, so a taken name is
            // retried with the next one instead of being reported.
            var taken = model.types
            for _ in 0..<50 {
                let name = TypeRows.newTypeName(existing: taken)
                do {
                    let type = try await model.store.createType(name: name, parentID: nil, colorHex: nil)
                    focusRequest = type.id
                    navigation.selectedTypeID = type.id
                    return
                } catch StoreError.duplicateTypeName {
                    taken.append(ActivityType(name: name, colorHex: "#000000"))
                } catch {
                    model.alert = AppAlert(error: error)
                    return
                }
            }
        }
    }

    private func move(_ id: UUID, _ offset: Int) {
        guard let change = TypeRows.reorder(id, by: offset, in: model.types) else { return }
        model.perform { try await $0.reorderTypes(parentID: change.parentID, orderedIDs: change.orderedIDs) }
    }
}

// MARK: - List

private struct TypeList: View {
    let active: [TypeListRow]
    let archived: [TypeListRow]
    let selection: UUID?
    let select: (UUID) -> Void
    let move: (UUID, Int) -> Void
    let unarchive: (UUID) -> Void

    static let keyWidth: CGFloat = 30
    static let entriesWidth: CGFloat = 70
    static let totalWidth: CGFloat = 90
    static let actionWidth: CGFloat = 92

    var body: some View {
        VStack(spacing: 0) {
            columnHeader
            ForEach(active) { row in
                divider
                rowView(row)
            }
            if !archived.isEmpty {
                divider
                SectionLabel("Archived")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Theme.tableHeader)
                ForEach(archived) { row in
                    divider
                    rowView(row)
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.hairline))
    }

    private var divider: some View {
        Rectangle().fill(Theme.hairline).frame(height: 1)
    }

    private var columnHeader: some View {
        HStack(spacing: 12) {
            Text("Key").fixedSize().frame(width: Self.keyWidth, alignment: .leading)
            Text("Type").frame(maxWidth: .infinity, alignment: .leading)
            Text("Entries").frame(width: Self.entriesWidth, alignment: .trailing)
            Text("All time").frame(width: Self.totalWidth, alignment: .trailing)
            Color.clear.frame(width: Self.actionWidth, height: 1)
        }
        .font(.system(size: 11, weight: .semibold))
        .kerning(0.66)
        .textCase(.uppercase)
        .foregroundStyle(Theme.secondaryText)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Theme.tableHeader)
        .accessibilityHidden(true)
    }

    private func rowView(_ row: TypeListRow) -> some View {
        let isSelected = row.id == selection
        return Button { select(row.id) } label: {
            HStack(spacing: 12) {
                ZStack(alignment: .leading) {
                    Color.clear.frame(width: Self.keyWidth, height: 1)
                    if let key = row.key {
                        Text("\(key)")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.secondaryText)
                            .frame(width: 18, height: 18)
                            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Theme.controlBorder))
                    }
                }
                HStack(spacing: 8) {
                    TypeDot(row.colorHex, size: 12)
                    Text(row.name)
                        .fontWeight(isSelected ? .semibold : .regular)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .foregroundStyle(row.isArchived ? Theme.secondaryText : Theme.text)
                }
                .padding(.leading, row.isChild ? 22 : 0)
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(TypeRows.count(row.entryCount))
                    .frame(width: Self.entriesWidth, alignment: .trailing)
                Text(DurationFormat.hoursMinutes(row.allTimeSeconds))
                    .frame(width: Self.totalWidth, alignment: .trailing)
                Color.clear.frame(width: Self.actionWidth, height: 1)
            }
            .font(.system(size: 14))
            .monospacedDigit()
            .padding(.horizontal, 14)
            .frame(minHeight: 48)
            .background(isSelected ? Theme.highlight : Theme.windowBackground)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(row.name)
        .accessibilityValue(accessibilityValue(row))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        // Sits over the row's last column, outside the row's own button so its clicks are its own.
        .overlay(alignment: .trailing) {
            actions(for: row, isSelected: isSelected)
                .frame(width: Self.actionWidth, alignment: .trailing)
                .padding(.trailing, 14)
        }
    }

    @ViewBuilder
    private func actions(for row: TypeListRow, isSelected: Bool) -> some View {
        if row.isArchived {
            Button("Unarchive") { unarchive(row.id) }
                .controlSize(.small)
        } else if isSelected {
            HStack(spacing: 4) {
                Button { move(row.id, -1) } label: { Image(systemName: "chevron.up") }
                    .disabled(!row.canMoveUp)
                    .help("Move up")
                    .accessibilityLabel("Move \(row.name) up")
                Button { move(row.id, 1) } label: { Image(systemName: "chevron.down") }
                    .disabled(!row.canMoveDown)
                    .help("Move down")
                    .accessibilityLabel("Move \(row.name) down")
            }
            .controlSize(.small)
        }
    }

    private func accessibilityValue(_ row: TypeListRow) -> String {
        var parts: [String] = []
        if let key = row.key { parts.append("key \(key)") }
        parts.append("\(TypeRows.count(row.entryCount)) entries")
        parts.append(DurationFormat.hoursMinutes(row.allTimeSeconds))
        if row.isArchived { parts.append("archived") }
        return parts.joined(separator: ", ")
    }
}

// MARK: - Detail

private struct TypeDetail: View {
    @Environment(AppModel.self) private var model

    let type: ActivityType
    /// Nil until the counts have loaded; Delete and Merge wait for it.
    let entryCount: Int?
    @Binding var focusRequest: UUID?

    @State private var draftName = ""
    @State private var showingMerge = false
    @FocusState private var nameFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(type.name)
                .font(.system(size: 16, weight: .semibold))
                .lineLimit(2)
            nameField
            colors
            parentPicker
            Rectangle().fill(Theme.hairline).frame(height: 1)
            buttons
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.cardTint, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.hairline))
        .onAppear {
            draftName = type.name
            if focusRequest == type.id {
                focusRequest = nil
                nameFocused = true
            }
        }
        .onChange(of: type.name) { _, name in
            if !nameFocused { draftName = name }
        }
        .onChange(of: focusRequest) { _, id in
            if id == type.id {
                focusRequest = nil
                nameFocused = true
            }
        }
        .onChange(of: nameFocused) { _, focused in
            if !focused { commitName() }
        }
        .onDisappear { commitName() }
        .sheet(isPresented: $showingMerge) {
            TypeMergeSheet(source: type, entryCount: entryCount ?? 0, targets: TypeRows.mergeTargets(for: type, in: model.types))
        }
    }

    private var nameField: some View {
        VStack(alignment: .leading, spacing: 5) {
            fieldLabel("Name")
            TextField("Name", text: $draftName)
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .controlSize(.large)
                .withoutAutoFill()
                .focused($nameFocused)
                .onSubmit { commitName() }
                .accessibilityLabel("Name")
        }
    }

    private var colors: some View {
        VStack(alignment: .leading, spacing: 6) {
            fieldLabel("Color")
            HStack(spacing: 8) {
                ForEach(TypePalette.colors, id: \.hex) { color in
                    let isSelected = color.hex.caseInsensitiveCompare(type.colorHex) == .orderedSame
                    Button {
                        let id = type.id
                        model.perform { try await $0.setTypeColor(id: id, colorHex: color.hex) }
                    } label: {
                        Circle()
                            .fill(Theme.typeColor(color.hex))
                            .frame(width: 26, height: 26)
                            .padding(2)
                            .overlay(Circle().strokeBorder(isSelected ? Theme.text : Color.clear, lineWidth: 2))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(color.name)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
        }
    }

    private var parentPicker: some View {
        let parents = TypeRows.eligibleParents(for: type, in: model.types)
        let hasChildren = TypeRows.hasChildren(type.id, in: model.types)
        return VStack(alignment: .leading, spacing: 5) {
            fieldLabel("Parent")
            Picker("Parent", selection: parentBinding) {
                Text("None (top level)").tag(UUID?.none)
                // The current parent stays listed even if it could not be picked now (archived).
                if let current = type.parentID, !parents.contains(where: { $0.id == current }),
                   let parent = model.type(current) {
                    Text(parent.name).tag(UUID?.some(parent.id))
                }
                ForEach(parents) { parent in
                    Text(parent.name).tag(UUID?.some(parent.id))
                }
            }
            .labelsHidden()
            .controlSize(.large)
            .frame(maxWidth: .infinity, alignment: .leading)
            .disabled(hasChildren || type.isArchived)
        }
    }

    private var parentBinding: Binding<UUID?> {
        Binding(get: { type.parentID }, set: { parentID in
            let id = type.id
            model.perform { try await $0.setTypeParent(id: id, parentID: parentID) }
        })
    }

    private var buttons: some View {
        let canDelete = entryCount.map { TypeRows.canDelete(type, entryCount: $0, in: model.types) } ?? false
        let canMerge = entryCount != nil && !TypeRows.hasChildren(type.id, in: model.types)
            && !TypeRows.mergeTargets(for: type, in: model.types).isEmpty
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                archiveButton
                mergeButton.disabled(!canMerge)
                if canDelete { deleteButton }
            }
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    archiveButton
                    if canDelete { deleteButton }
                }
                mergeButton.disabled(!canMerge)
            }
        }
        .controlSize(.large)
    }

    private var archiveButton: some View {
        let id = type.id
        return Group {
            if type.isArchived {
                Button("Unarchive") { model.perform { try await $0.unarchiveType(id: id) } }
            } else {
                Button("Archive") {
                    let at = model.now()
                    model.perform { try await $0.archiveType(id: id, at: at) }
                }
            }
        }
    }

    private var mergeButton: some View {
        Button("Merge into another type…") { showingMerge = true }
    }

    private var deleteButton: some View {
        let id = type.id
        return Button(role: .destructive) {
            model.perform { try await $0.deleteType(id: id) }
        } label: {
            Text("Delete").foregroundStyle(Theme.destructive)
        }
    }

    private func fieldLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(Theme.bodyText)
    }

    /// Renames when the field holds something new. A refused name (empty or taken) shows the
    /// store's error and the field goes back to the saved name.
    private func commitName() {
        let id = type.id
        let saved = type.name
        let name = draftName
        // The store trims names, so surrounding spaces alone are no change. A type deleted or
        // merged away while its name was being edited has nothing left to rename.
        guard name.trimmingCharacters(in: .whitespacesAndNewlines) != saved, model.type(id) != nil else { return }
        Task {
            let renamed: Void? = await model.attempt { try await $0.renameType(id: id, to: name) }
            draftName = renamed == nil ? saved : name.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }
}

// MARK: - Merge

/// Pick the type to merge into, then confirm.
struct TypeMergeSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(Navigation.self) private var navigation
    @Environment(\.dismiss) private var dismiss

    let source: ActivityType
    let entryCount: Int
    let targets: [ActivityType]

    @State private var targetID: UUID?
    @State private var confirming = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Merge “\(source.name)” into another type")
                .font(.system(size: 16, weight: .semibold))
            Picker("Merge into", selection: $targetID) {
                Text("Choose a type").tag(UUID?.none)
                ForEach(targets) { target in
                    Text(target.name).tag(UUID?.some(target.id))
                }
            }
            .controlSize(.large)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Merge…") { confirming = true }
                    .keyboardShortcut(.defaultAction)
                    .disabled(target == nil)
            }
            .controlSize(.large)
        }
        .padding(20)
        .frame(width: 420)
        .alert(confirmation?.title ?? "", isPresented: $confirming, presenting: target) { target in
            Button("Merge", role: .destructive) { merge(into: target) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text(confirmation?.message ?? "")
        }
    }

    private var target: ActivityType? {
        targetID.flatMap { id in targets.first { $0.id == id } }
    }

    private var confirmation: TypeRows.MergeConfirmation? {
        target.map { TypeRows.mergeConfirmation(source: source.name, target: $0.name, entries: entryCount) }
    }

    private func merge(into target: ActivityType) {
        let source = source.id
        let targetID = target.id
        let at = model.now()
        dismiss()
        Task {
            guard await model.attempt({ try await $0.mergeType(source, into: targetID, at: at) }) != nil else { return }
            navigation.selectedTypeID = targetID
        }
    }
}
