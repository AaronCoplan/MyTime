import MyTimeCore
import SwiftUI

/// The import sheet for a chosen file: a preview of what importing it would do, or why it can't.
public struct ImportSheet: View {
    private let file: Navigation.ImportFile

    @Environment(AppModel.self) private var model
    @Environment(Navigation.self) private var navigation
    @Environment(AppActions.self) private var actions
    @Environment(\.dismiss) private var dismiss

    @State private var content: ImportContent?
    @State private var nesting: Set<String> = []
    /// Names of the aTimeLogger types whose box is unchecked. Empty at first: everything is imported.
    @State private var excluded: Set<String> = []
    @State private var isImporting = false
    /// Set when the store reports this file was imported before.
    @State private var alreadyImported: ImportBatch?
    /// Problems the store found while importing, shown in place of the preview.
    @State private var applyProblems: [String]?
    @State private var applyError: String?

    public init(file: Navigation.ImportFile) {
        self.file = file
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            switch content {
            case nil:
                loading
            case .aTimeLogger(let parsed, let batch):
                if let batch = alreadyImported ?? batch {
                    alreadyImportedView(parsed, batch: batch)
                } else {
                    aTimeLogger(ATimeLoggerPreview(parsed, existingTypes: model.types, excluded: excluded,
                                                   calendar: model.calendar))
                }
            case .myTime(let rows, let outcome, let lineCount):
                if let applyProblems {
                    problems(title: "Import MyTime CSV", lines: applyProblems, lineCount: lineCount)
                } else {
                    myTime(rows: rows, outcome: outcome, lineCount: lineCount)
                }
            case .problems(let kind, let lines, let lineCount):
                problems(title: kind == .aTimeLogger ? "Import from aTimeLogger" : "Import MyTime CSV",
                         lines: lines, lineCount: lineCount)
            case .unknown(let lineCount):
                notImportable(message: "This file isn’t a MyTime CSV or an aTimeLogger export", lineCount: lineCount)
            case .unreadable(let message):
                notImportable(message: message, lineCount: nil)
            }
        }
        .padding(24)
        .frame(width: 680, alignment: .topLeading)
        .background(Theme.windowBackground)
        .task(id: file.id) { await load() }
    }

    private func load() async {
        content = nil
        alreadyImported = nil
        applyProblems = nil
        applyError = nil
        let loaded = await ImportContent.load(file.url, store: model.store, calendar: model.calendar)
        // Another file was chosen while this one loaded; its own task fills the sheet.
        guard !Task.isCancelled else { return }
        excluded = []
        if case .aTimeLogger(let parsed, _) = loaded {
            nesting = ATimeLoggerPreview(parsed, existingTypes: model.types, calendar: model.calendar).defaultNesting
        }
        content = loaded
    }

    // MARK: States

    private var loading: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Import").font(.system(size: 20, weight: .bold))
            fileRow(lineCount: nil)
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Reading file…").foregroundStyle(Theme.secondaryText)
            }
            .frame(maxWidth: .infinity, minHeight: 80)
            buttons { closeButton("Cancel") }
        }
    }

    private func aTimeLogger(_ preview: ATimeLoggerPreview) -> some View {
        let colors = preview.colors(nesting: nesting)
        let count = preview.entryCount.formatted()
        return VStack(alignment: .leading, spacing: 16) {
            title("Import from aTimeLogger")
            fileRow(lineCount: preview.file.lineCount)
            ImportTiles(tiles: [
                (count, "entries to add"),
                (preview.typesToCreate.formatted(), "types to create"),
                (preview.yearSpan(calendar: model.calendar), preview.dateRange(calendar: model.calendar)),
            ])
            VStack(alignment: .leading, spacing: 2) {
                SectionLabel("Types")
                ImportList(items: preview.rows) { row in
                    typeRow(row, color: colors[row.name])
                }
            }
            buttons {
                if isImporting {
                    ProgressView().controlSize(.small)
                    Text("Importing…").foregroundStyle(Theme.secondaryText)
                } else {
                    errorText
                }
                closeButton("Cancel").disabled(isImporting)
                Button(preview.entryCount == 1 ? "Import 1 entry" : "Import \(count) entries") {
                    applyATimeLogger(preview)
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(isImporting || preview.entryCount == 0)
            }
        }
    }

    /// One type of the file: a box that decides whether it is imported, then what it is and where
    /// it goes. A type that is left out is dimmed and says nothing about where it would go.
    private func typeRow(_ row: ATimeLoggerPreview.Row, color: String?) -> some View {
        HStack(spacing: 12) {
            Toggle("Import \(row.name)", isOn: includedBinding(row.name))
                .toggleStyle(.checkbox)
                .labelsHidden()
                .disabled(isImporting)
            HStack(spacing: 8) {
                TypeDot(color ?? "#888888")
                    .opacity(row.isIncluded ? 1 : 0.4)
                Text(row.name).lineLimit(1).truncationMode(.tail)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(row.entryCount == 1 ? "1 entry" : "\(row.entryCount.formatted()) entries")
                .monospacedDigit()
                .frame(width: 100, alignment: .trailing)
            // A stack, not a Group: the column keeps its width when the row is left out and it is empty.
            ZStack(alignment: .leading) {
                if row.isIncluded {
                    switch row.placement {
                    case .existing:
                        Text("existing").foregroundStyle(Theme.secondaryText)
                    case .topLevel:
                        Text("top level").foregroundStyle(Theme.secondaryText)
                    case .nestable(let parent):
                        Toggle("Nest under \(parent)", isOn: nestingBinding(row.name))
                            .toggleStyle(.checkbox)
                            .disabled(isImporting)
                    }
                }
            }
            .lineLimit(1)
            .frame(width: 270, alignment: .leading)
        }
        .font(.system(size: 14))
        .foregroundStyle(row.isIncluded ? Color.primary : Theme.secondaryText)
    }

    private func alreadyImportedView(_ parsed: ATimeLoggerImport, batch: ImportBatch) -> some View {
        let day = batch.importedAt.formatted(
            Date.FormatStyle(calendar: model.calendar, timeZone: model.calendar.timeZone).month(.abbreviated).day().year())
        return VStack(alignment: .leading, spacing: 16) {
            title("Import from aTimeLogger")
            fileRow(lineCount: parsed.lineCount)
            Text("Already imported on \(day)")
                .font(.system(size: 14))
            buttons { closeButton("Close").keyboardShortcut(.defaultAction) }
        }
    }

    private func myTime(rows: [CSVEntryRow], outcome: CSVImportOutcome, lineCount: Int) -> some View {
        let names = outcome.newTypeNames.map { NamedRow(name: $0) }
        return VStack(alignment: .leading, spacing: 16) {
            title("Import MyTime CSV")
            fileRow(lineCount: lineCount)
            ImportTiles(tiles: [
                (outcome.newEntries.formatted(), "new entries"),
                (outcome.updatedEntries.formatted(), "updated entries"),
                (outcome.unchangedEntries.formatted(), "unchanged entries"),
            ])
            if !names.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    SectionLabel("Types to create")
                    ImportList(items: names) { row in
                        Text(row.name)
                            .font(.system(size: 14))
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            buttons {
                if isImporting {
                    ProgressView().controlSize(.small)
                    Text("Importing…").foregroundStyle(Theme.secondaryText)
                } else {
                    errorText
                }
                closeButton("Cancel").disabled(isImporting)
                Button("Import") { applyMyTime(rows) }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(isImporting || outcome.newEntries + outcome.updatedEntries == 0)
            }
        }
    }

    private func problems(title text: String, lines: [String], lineCount: Int) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            title(text)
            fileRow(lineCount: lineCount)
            ImportProblemList(lines: lines)
            buttons { closeButton("Close").keyboardShortcut(.defaultAction) }
        }
    }

    private func notImportable(message: String, lineCount: Int?) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            title("Import")
            fileRow(lineCount: lineCount)
            Text(message).font(.system(size: 14))
            buttons { closeButton("Close").keyboardShortcut(.defaultAction) }
        }
    }

    // MARK: Pieces

    private func title(_ text: String) -> some View {
        Text(text).font(.system(size: 20, weight: .bold))
    }

    private func fileRow(lineCount: Int?) -> some View {
        ImportFileRow(name: file.url.lastPathComponent, lineCount: lineCount) {
            actions.chooseImportFile()
        }
        .disabled(isImporting)
    }

    private func buttons(@ViewBuilder _ content: () -> some View) -> some View {
        HStack(spacing: 10) {
            Spacer(minLength: 0)
            content()
        }
        .controlSize(.large)
        .padding(.top, 4)
    }

    private func closeButton(_ title: String) -> some View {
        Button(title) { dismiss() }
            .keyboardShortcut(.cancelAction)
    }

    @ViewBuilder
    private var errorText: some View {
        if let applyError {
            Text(applyError)
                .font(.system(size: 13))
                .foregroundStyle(Theme.destructive)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func includedBinding(_ name: String) -> Binding<Bool> {
        Binding {
            !excluded.contains(name)
        } set: { on in
            if on { excluded.remove(name) } else { excluded.insert(name) }
        }
    }

    private func nestingBinding(_ name: String) -> Binding<Bool> {
        Binding {
            nesting.contains(name)
        } set: { on in
            if on { nesting.insert(name) } else { nesting.remove(name) }
        }
    }

    // MARK: Importing

    private func applyATimeLogger(_ preview: ATimeLoggerPreview) {
        let parsed = preview.selection
        let parents = preview.parents(nesting: nesting)
        let at = model.now()
        isImporting = true
        applyError = nil
        Task {
            defer { isImporting = false }
            do {
                _ = try await model.store.applyATimeLoggerImport(parsed, parents: parents, at: at)
                guard isStillShown else { return }
                navigation.section = .history
                navigation.historyDate = parsed.lastDay
                dismiss()
            } catch StoreError.fileAlreadyImported(let batch) {
                alreadyImported = batch
            } catch {
                applyError = ImportContent.problemLines(error).joined(separator: "\n")
            }
        }
    }

    /// False once another file has been chosen from elsewhere (Settings has its own Import
    /// button) while this sheet's import ran. Dismissing then would close that file's sheet.
    private var isStillShown: Bool { navigation.importFile?.id == file.id }

    private func applyMyTime(_ rows: [CSVEntryRow]) {
        isImporting = true
        applyError = nil
        Task {
            defer { isImporting = false }
            do {
                _ = try await model.store.applyCSVImport(rows)
                guard isStillShown else { return }
                dismiss()
            } catch {
                applyProblems = ImportContent.problemLines(error)
            }
        }
    }
}

private struct NamedRow: Identifiable {
    let name: String
    var id: String { name }
}
