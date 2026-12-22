import SwiftUI
import SwiftData

struct TemplatePickerView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    let viewModel: HomeViewModel
    @State private var selectedTemplateIds: Set<UUID> = []
    @State private var showingPaywall = false

    private var categoriesWithTemplates: [(category: TrackerCategory, templates: [TemplateItem])] {
        viewModel.categories.compactMap { category in
            let templates = CategoryTemplates.templates(for: category.name)
            guard !templates.isEmpty else { return nil }
            return (category: category, templates: templates)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if let error = viewModel.lastError {
                    Section { ErrorNotice(message: error) { viewModel.lastError = nil } }
                }
                if let room = viewModel.room {
                    Section {
                        Text("\(selectedTemplateIds.count) of \(room) selected")
                            .font(.headline)
                        Button("See Premium") { showingPaywall = true }
                    } footer: {
                        Text("The free plan holds \(FreeTierLimits.maxTrackers) active trackers.")
                    }
                }

                ForEach(categoriesWithTemplates, id: \.category.id) { group in
                    Section {
                        ForEach(group.templates) { template in
                            templateRow(template: template, category: group.category)
                        }
                    } header: {
                        CategoryHeader(category: group.category)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Add Templates")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") { addSelectedTemplates() }
                    .disabled(selectedTemplateIds.isEmpty)
                }
            }
            .sheet(isPresented: $showingPaywall) {
                PaywallView()
            }
        }
    }

    private func templateRow(template: TemplateItem, category: TrackerCategory) -> some View {
        let isSelected = selectedTemplateIds.contains(template.id)
        return Button {
            toggleSelection(template)
        } label: {
            HStack(spacing: 12) {
                if !typeSize.isAccessibilitySize { IconTile(iconName: template.iconName, colorHex: category.colorHex) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(template.name)
                    Text(ReminderInterval.text(days: template.reminderIntervalDays))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isSelected ? Color.accentColor : .secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isFull && !isSelected)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var isFull: Bool {
        viewModel.room.map { selectedTemplateIds.count >= $0 } ?? false
    }

    private func toggleSelection(_ template: TemplateItem) {
        if selectedTemplateIds.contains(template.id) {
            selectedTemplateIds.remove(template.id)
        } else {
            selectedTemplateIds.insert(template.id)
        }
    }

    private func addSelectedTemplates() {
        let new = categoriesWithTemplates.flatMap { group in
            group.templates.filter { selectedTemplateIds.contains($0.id) }.map { template in
                TrackerStore.NewTracker(
                    name: template.name,
                    categoryId: group.category.id,
                    reminderIntervalDays: template.reminderIntervalDays,
                    iconName: template.iconName
                )
            }
        }
        switch viewModel.create(new) {
        case .created: dismiss()
        case .limitReached: showingPaywall = true
        case .failed: break // the notice at the top says so
        }
    }
}

#Preview {
    TemplatePickerView(viewModel: HomeViewModel(modelContext: {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try! ModelContainer(
            for: TrackerItem.self, CompletionLog.self, TrackerCategory.self,
            configurations: config
        )
        return container.mainContext
    }()))
}
