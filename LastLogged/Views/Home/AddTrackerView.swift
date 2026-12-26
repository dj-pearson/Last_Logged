import SwiftData
import SwiftUI

struct AddTrackerView: View {
    @Environment(\.dismiss) private var dismiss
    let viewModel: HomeViewModel
    let editingItem: TrackerItem?

    @State private var name: String
    @State private var selectedCategoryId: UUID?
    @State private var hasReminder: Bool
    @State private var reminderInterval: ReminderInterval
    @State private var selectedIcon: String
    @State private var sheet: FormSheet?
    @State private var original: FormDraft.Tracker?
    @State private var isAskingToDiscard = false
    @FocusState private var isNameFocused: Bool

    private enum FormSheet: Identifiable {
        case paywall, newCategory
        var id: Self { self }
    }

    init(viewModel: HomeViewModel, editingItem: TrackerItem? = nil) {
        self.viewModel = viewModel
        self.editingItem = editingItem
        _name = State(initialValue: editingItem?.name ?? "")
        _selectedCategoryId = State(initialValue: editingItem?.categoryId)
        _selectedIcon = State(initialValue: editingItem?.iconName ?? TrackerIcon.fallback)
        // On for a new tracker: knowing when it's due again is why most are added.
        _hasReminder = State(initialValue: editingItem.map { ($0.reminderIntervalDays ?? 0) > 0 } ?? true)
        _reminderInterval = State(
            initialValue: editingItem?.reminderIntervalDays.map(ReminderInterval.init(days:))
                ?? ReminderInterval(value: 1, unit: .months)
        )
    }

    var body: some View {
        NavigationStack {
            Form {
                if let error = viewModel.lastError {
                    Section { ErrorNotice(message: error) { viewModel.lastError = nil } }
                }
                Section {
                    TextField("Name", text: $name, prompt: Text("Oil change, haircut, dentist"))
                        .focused($isNameFocused)
                        .accessibilityIdentifier("tracker-name")
                        .onChange(of: name) { _, newValue in
                            if newValue.count > InputSanitizer.maxTrackerNameLength {
                                name = String(newValue.prefix(InputSanitizer.maxTrackerNameLength))
                            }
                        }
                    IconPickerRow(selectedIcon: $selectedIcon)
                } footer: {
                    if name.count >= InputSanitizer.maxTrackerNameLength - 10 {
                        Text("\(InputSanitizer.remainingCharacters(text: name, maxLength: InputSanitizer.maxTrackerNameLength)) characters left")
                    }
                }
                categorySection
                reminderSection
            }
            .navigationTitle(editingItem == nil ? "New Tracker" : "Edit Tracker")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { if hasChanges { isAskingToDiscard = true } else { dismiss() } }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { saveTracker() }
                        .disabled(!canSave)
                }
            }
            .onAppear {
                selectAvailableCategory()
                if original == nil { original = draft }
                if editingItem == nil { isNameFocused = true }
            }
            .sheet(item: $sheet) { sheet in
                switch sheet {
                case .paywall: PaywallView()
                case .newCategory: NewCategorySheet { selectedCategoryId = $0 }
                }
            }
        }
        .confirmsDiscard(hasChanges, isAsking: $isAskingToDiscard) { dismiss() }
    }

    private var draft: FormDraft.Tracker {
        FormDraft.Tracker(
            name: name, categoryId: selectedCategoryId, hasReminder: hasReminder,
            reminder: reminderInterval, iconName: selectedIcon
        )
    }

    private var hasChanges: Bool { FormDraft.hasChanges(from: original, to: draft) }

    // MARK: - Category

    private var categorySection: some View {
        Section {
            if viewModel.categories.isEmpty {
                Text("Every tracker needs a category, and you don't have any.")
                    .foregroundStyle(.secondary)
                Button("Bring Back the Standard Categories") {
                    viewModel.restoreDefaultCategories()
                    selectAvailableCategory()
                }
            } else {
                Picker("Category", selection: $selectedCategoryId) {
                    ForEach(viewModel.categories, id: \.id) { category in
                        Label(category.name, systemImage: SymbolName.drawable(category.iconName))
                            .tag(Optional(category.id))
                    }
                }
                .pickerStyle(.navigationLink)
            }
            Button("New Category") { sheet = .newCategory }
        }
    }

    // MARK: - Reminder

    private var reminderSection: some View {
        Section {
            Toggle("Remind Me", isOn: $hasReminder.animation()).tint(Color.accentColor)
            if hasReminder {
                LabeledContent("Every") {
                    TextField("Number", text: $reminderInterval.typedValue)
                        .accessibilityIdentifier("reminder-number")
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                        .accessibilityLabel("Every how many")
                }
                Picker("Unit", selection: $reminderInterval.unit) {
                    ForEach(ReminderInterval.Unit.allCases) { Text($0.name).tag($0) }
                }
                .onChange(of: reminderInterval.unit) { reminderInterval = reminderInterval.clamped }
            }
        } header: {
            Text("Reminder")
        } footer: {
            if hasReminder {
                if reminderInterval == reminderInterval.clamped {
                    Text("\(reminderInterval.text), counted from the last time you log it.")
                } else {
                    // Kept while typing, so that clearing the field to type a new number works.
                    Text("Between 1 and \(reminderInterval.unit.largestValue). This will be saved as \(reminderInterval.clamped.lengthText).")
                        .foregroundStyle(UrgencyLevel.overdue.color)
                }
            }
        }
    }

    // MARK: - Saving

    private var canSave: Bool {
        !InputSanitizer.sanitizeTrackerName(name).isEmpty && selectedCategoryId != nil
    }

    /// The tracker's category may have been deleted on another device.
    private func selectAvailableCategory() {
        if !viewModel.categories.contains(where: { $0.id == selectedCategoryId }) {
            selectedCategoryId = viewModel.categories.first?.id
        }
    }

    private func saveTracker() {
        guard canSave, let categoryId = selectedCategoryId else { return }
        let cleanName = InputSanitizer.sanitizeTrackerName(name)
        let days = hasReminder ? reminderInterval.days : nil
        if let editingItem {
            guard viewModel.updateItem(
                editingItem, name: cleanName, categoryId: categoryId, reminderIntervalDays: days, iconName: selectedIcon
            ) else { return }
            dismiss()
            return
        }
        switch viewModel.createItem(
            name: cleanName, categoryId: categoryId, reminderIntervalDays: days, iconName: selectedIcon
        ) {
        case .created: dismiss()
        // What was typed stays. It can be saved once there is room, or on a second try.
        case .limitReached: sheet = .paywall
        case .failed: break
        }
    }
}

/// A category made on the way to a tracker, and picked for it at once.
private struct NewCategorySheet: View {
    let onCreate: (UUID) -> Void
    @Environment(\.modelContext) private var modelContext
    @State private var viewModel: CategoriesViewModel?

    var body: some View {
        Group {
            if let viewModel {
                CategoryFormView(viewModel: viewModel, category: nil) {
                    if let newest = viewModel.categories.last { onCreate(newest.id) }
                }
            } else {
                ProgressView()
            }
        }
        .onAppear {
            if viewModel == nil { viewModel = CategoriesViewModel(modelContext: modelContext) }
        }
    }
}

#Preview {
    AddTrackerView(viewModel: HomeViewModel(modelContext: {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try! ModelContainer(
            for: TrackerItem.self, CompletionLog.self, TrackerCategory.self,
            configurations: config
        )
        return container.mainContext
    }()))
}
