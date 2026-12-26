import SwiftData
import SwiftUI

/// A date and a note for a log: a new one, or one that is being corrected.
struct QuickLogSheet: View {
    let trackerName: String
    let iconName: String
    let isEditing: Bool
    /// Saves, and says whether that worked. On failure the sheet stays, with what was typed.
    let onConfirm: (_ completedAt: Date, _ notes: String?) -> Bool

    @Environment(\.dismiss) private var dismiss
    @State private var completedAt: Date
    @State private var notes: String
    @State private var hasFailed = false
    @State private var isAskingToDiscard = false
    private let original: FormDraft.Log

    private let notesLimit = InputSanitizer.maxNotesLength

    init(item: TrackerItem, editing log: CompletionLog? = nil, onConfirm: @escaping (Date, String?) -> Bool) {
        trackerName = item.name
        iconName = item.iconName
        isEditing = log != nil
        self.onConfirm = onConfirm
        _completedAt = State(initialValue: log?.completedAt ?? Date())
        _notes = State(initialValue: log?.notes ?? "")
        original = FormDraft.Log(completedAt: log?.completedAt ?? Date(), notes: log?.notes ?? "")
    }

    private var hasChanges: Bool {
        FormDraft.hasChanges(from: original, to: FormDraft.Log(completedAt: completedAt, notes: notes))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Label(trackerName, systemImage: SymbolName.drawable(iconName))
                        .font(.headline)
                    DatePicker(
                        "When",
                        selection: $completedAt,
                        in: ...max(Date(), completedAt),
                        displayedComponents: [.date, .hourAndMinute]
                    )
                }

                Section {
                    TextField("Notes", text: $notes, prompt: Text("Mileage, brand, who you called"), axis: .vertical)
                        .lineLimit(3...8)
                        .accessibilityIdentifier("log-notes")
                        .onChange(of: notes) { _, newValue in
                            if newValue.count > notesLimit { notes = String(newValue.prefix(notesLimit)) }
                        }
                } header: {
                    Text("Notes")
                } footer: {
                    if notes.count > notesLimit - 200 {
                        Text("\(notesLimit - notes.count) characters left")
                    }
                }

                if hasFailed {
                    Section { ErrorNotice(message: String(localized: "error.saveFailed")) { hasFailed = false } }
                }
            }
            .navigationTitle(isEditing ? "Edit Entry" : "Log")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { if hasChanges { isAskingToDiscard = true } else { dismiss() } }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isEditing ? "Save" : "Log") {
                        if onConfirm(completedAt, notes) { dismiss() } else { hasFailed = true }
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .confirmsDiscard(hasChanges, isAsking: $isAskingToDiscard) { dismiss() }
    }
}

#Preview {
    QuickLogSheet(item: TrackerItem(name: "HVAC Filter", categoryId: UUID(), reminderIntervalDays: 90)) { _, _ in true }
}
