import SwiftUI
import SwiftData

struct TemplatePickerView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    let viewModel: HomeViewModel
    @State private var selectedTemplateIds: Set<String> = []
    @State private var showingPaywall = false

    private var categoriesWithTemplates: [(category: TrackerCategory, templates: [TemplateItem])] {
        CategoryTemplates.groups(for: viewModel.categories)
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

                if categoriesWithTemplates.isEmpty {
                    emptyState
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

    /// Templates come with the standard categories. Without them there is nothing to pick.
    private var emptyState: some View {
        ContentUnavailableView {
            Label("No Templates", systemImage: "square.stack.3d.up.slash")
        } description: {
            if viewModel.categories.isEmpty {
                Text("Templates come with the standard categories, and you don't have any categories.")
            } else {
                Text("Templates come with the standard categories, and those have been deleted. You can still add a tracker of your own.")
            }
        } actions: {
            if viewModel.categories.isEmpty {
                Button("Bring Back the Standard Categories") { viewModel.restoreDefaultCategories() }
                    .buttonStyle(.bordered)
            }
        }
        .listRowBackground(Color.clear)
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
                    .accessibilityHidden(true)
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
