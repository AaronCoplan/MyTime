import MyTimeCore
import SwiftUI

/// The inline editor, under the row being edited or at the top of the list for a new entry.
struct HistoryEntryEditor: View {
    @Environment(AppModel.self) private var model
    @Binding var draft: EntryDraft
    let isSaving: Bool
    let onSave: () -> Void
    let onCancel: () -> Void
    let onDelete: () -> Void

    @State private var isConfirmingDelete = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Narrow windows put the comment on its own line rather than squeezing every field.
            ViewThatFits(in: .horizontal) {
                // Aligning on the labels keeps them in one line although the controls differ in height.
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    typeField
                    startField
                    endField
                    commentField
                }
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        typeField
                        startField
                        endField
                    }
                    commentField
                }
                VStack(alignment: .leading, spacing: 10) {
                    typeField
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        startField
                        endField
                    }
                    commentField
                }
            }

            // Ticks for a running entry: its duration grows, and a start just ahead of now becomes
            // valid. Ticks for an end ahead of now too, so Save comes on when that time has passed.
            HistoryTicking(isLive: draft.isRunning || draft.end > model.now(), now: model.now) { now in
                let problem = draft.problem(now: now)
                HStack(spacing: 10) {
                    Text("Duration \(Text(DurationFormat.clock(draft.durationSeconds(now: now))).fontWeight(.bold))\(problem.map { " · \($0.message)" } ?? "")")
                        .foregroundStyle(problem == nil ? Theme.bodyText : Theme.destructive)
                        .font(.system(size: 13))
                        .monospacedDigit()
                        .frame(maxWidth: .infinity, alignment: .leading)

                    if !draft.isNew {
                        Button("Delete entry", role: .destructive) { isConfirmingDelete = true }
                            .buttonStyle(HistoryTextButtonStyle(color: Theme.destructive))
                            .padding(.trailing, 4)
                            .disabled(isSaving)
                    }
                    Button("Cancel", action: onCancel)
                        .buttonStyle(HistorySecondaryButtonStyle())
                        .keyboardShortcut(.cancelAction)
                    Button("Save", action: onSave)
                        .buttonStyle(HistoryPrimaryButtonStyle())
                        .disabled(problem != nil || isSaving)
                }
            }
        }
        .padding(HistoryStyle.rowPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.editorBackground)
        .confirmationDialog("Delete this entry?", isPresented: $isConfirmingDelete) {
            Button("Delete entry", role: .destructive, action: onDelete)
            Button("Cancel", role: .cancel) {}
        }
    }

    private var typeField: some View {
        field("Type") {
            Picker("Type", selection: $draft.typeID) {
                ForEach(choosableTypes) { type in
                    Text(type.name).tag(type.id)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .frame(minWidth: 150)
            .fixedSize()
        }
    }

    private var startField: some View {
        field("Start") {
            DatePicker("Start", selection: Binding(get: { draft.start }, set: { draft.setStart($0) }),
                       displayedComponents: [.date, .hourAndMinute])
                .labelsHidden()
                .datePickerStyle(.field)
                .fixedSize()
        }
    }

    private var endField: some View {
        field("End") {
            if draft.isRunning {
                Text("running")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                    .frame(minHeight: 22)
                    .accessibilityLabel("End: running")
            } else {
                DatePicker("End", selection: Binding(get: { draft.end }, set: { draft.setEnd($0) }),
                           displayedComponents: [.date, .hourAndMinute])
                    .labelsHidden()
                    .datePickerStyle(.field)
                    .fixedSize()
            }
        }
    }

    private var commentField: some View {
        field("Comment") {
            TextField("Comment", text: $draft.comment, prompt: Text("Add a comment"))
                .textFieldStyle(.roundedBorder)
                .withoutAutoFill()
                .onSubmit { if canSave { onSave() } }
        }
        .frame(minWidth: 180, maxWidth: .infinity)
    }

    private var canSave: Bool { draft.canSave(now: model.now()) && !isSaving }

    /// Active types, plus the entry's own type if it has since been archived.
    private var choosableTypes: [ActivityType] {
        var types = model.displayTypes
        if !types.contains(where: { $0.id == draft.typeID }), let current = model.type(draft.typeID) {
            types.append(current)
        }
        return types
    }

    private func field(_ label: String, @ViewBuilder control: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(Theme.bodyText)
                .accessibilityHidden(true)
            control()
        }
    }
}
