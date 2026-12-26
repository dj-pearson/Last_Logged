import SwiftData
import SwiftUI

struct CategoriesView: View {
    @Environment(\.modelContext) private var modelContext
    @State private var viewModel: CategoriesViewModel?
    @State private var editing: Editing?
    @State private var deleting: TrackerCategory?

    private enum Editing: Identifiable {
        case new
        case existing(TrackerCategory)

        var id: UUID? {
            if case .existing(let category) = self { return category.id }
            return nil
        }
        var category: TrackerCategory? {
            if case .existing(let category) = self { return category }
            return nil
        }
    }

    var body: some View {
        List {
            if let viewModel {
                if let error = viewModel.lastError {
                    ErrorNotice(message: error) { viewModel.lastError = nil }
                }
                Section {
                    ForEach(viewModel.categories, id: \.id) { category in
                        row(category, viewModel: viewModel)
                    }
                    .onMove(perform: viewModel.move)
                } footer: {
                    Text("Hold and drag to change the order.")
                }
            }
        }
        .navigationTitle("Categories")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("New Category", systemImage: "plus") { editing = .new }
            }
        }
        .onAppear {
            if viewModel == nil { viewModel = CategoriesViewModel(modelContext: modelContext) }
        }
        .sheet(item: $editing) { editing in
            if let viewModel { CategoryFormView(viewModel: viewModel, category: editing.category) }
        }
        .sheet(item: $deleting) { category in
            if let viewModel { DeleteCategoryView(viewModel: viewModel, category: category) }
        }
    }

    private func row(_ category: TrackerCategory, viewModel: CategoriesViewModel) -> some View {
        let count = viewModel.trackerCounts[category.id] ?? 0
        return Button { editing = .existing(category) } label: {
            HStack(spacing: 12) {
                IconTile(iconName: category.iconName, colorHex: category.colorHex)
                VStack(alignment: .leading, spacing: 2) {
                    Text(category.name).foregroundStyle(Color.primary)
                    Text("\(count) trackers")
                        .font(.subheadline)
                        .foregroundStyle(Color(.secondaryLabel))
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .accessibilityElement(children: .combine)
        .swipeActions(allowsFullSwipe: false) {
            // With no other category there is nowhere for its trackers to go.
            if viewModel.categories.count > 1 {
                Button("Delete", systemImage: "trash", role: .destructive) { deleting = category }
            }
        }
    }
}

struct CategoryFormView: View {
    let viewModel: CategoriesViewModel
    let category: TrackerCategory?
    var onSave: () -> Void = {}

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var iconName: String
    @State private var colorHex: String
    @State private var problem: String?
    @State private var isAskingToDiscard = false
    private let original: FormDraft.Category

    init(viewModel: CategoriesViewModel, category: TrackerCategory?, onSave: @escaping () -> Void = {}) {
        self.viewModel = viewModel
        self.category = category
        self.onSave = onSave
        _name = State(initialValue: category?.name ?? "")
        _iconName = State(initialValue: category?.iconName ?? "tag.fill")
        _colorHex = State(initialValue: category?.colorHex ?? Palette.defaultCategory)
        original = FormDraft.Category(
            name: category?.name ?? "", iconName: category?.iconName ?? "tag.fill",
            colorHex: category?.colorHex ?? Palette.defaultCategory
        )
    }

    private var hasChanges: Bool {
        FormDraft.hasChanges(from: original, to: FormDraft.Category(name: name, iconName: iconName, colorHex: colorHex))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name, prompt: Text("Garden, garage, work"))
                        .onChange(of: name) { _, newValue in
                            problem = nil
                            if newValue.count > InputSanitizer.maxCategoryNameLength {
                                name = String(newValue.prefix(InputSanitizer.maxCategoryNameLength))
                            }
                        }
                    IconPickerRow(selectedIcon: $iconName)
                } footer: {
                    if let problem { Text(problem).foregroundStyle(UrgencyLevel.overdue.color) }
                }
                Section("Color") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 64))], spacing: 8) {
                        ForEach(Array(choices.enumerated()), id: \.element) { index, hex in
                            swatch(hex, number: index + 1)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
            .navigationTitle(category == nil ? "New Category" : "Edit Category")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { if hasChanges { isAskingToDiscard = true } else { dismiss() } }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        problem = viewModel.save(category, name: name, iconName: iconName, colorHex: colorHex)
                        guard problem == nil else { return }
                        onSave()
                        dismiss()
                    }
                    .disabled(InputSanitizer.sanitizeCategoryName(name).isEmpty)
                }
            }
        }
        .confirmsDiscard(hasChanges, isAsking: $isAskingToDiscard) { dismiss() }
    }

    /// A color from the website or a later version stays choosable.
    private var choices: [String] {
        guard let current = category?.colorHex.uppercased(), !Palette.categoryChoices.contains(current) else {
            return Palette.categoryChoices
        }
        return Palette.categoryChoices + [current]
    }

    private func swatch(_ hex: String, number: Int) -> some View {
        let isSelected = colorHex.uppercased() == hex
        return Button { colorHex = hex } label: {
            IconTile(iconName: iconName, colorHex: hex)
                .padding(5)
                .overlay {
                    if isSelected {
                        RoundedRectangle(cornerRadius: 14).strokeBorder(Color.primary, lineWidth: 2)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Self.colorNames[hex] ?? String(localized: "Color \(number)"))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    static let colorNames: [String: String] = [
        "#4A90D9": String(localized: "Blue"), "#E74C3C": String(localized: "Red"),
        "#F39C12": String(localized: "Orange"), "#9B59B6": String(localized: "Purple"),
        "#2ECC71": String(localized: "Green"), "#1ABC9C": String(localized: "Turquoise"),
        "#1A8A7A": String(localized: "Teal"), "#E0699F": String(localized: "Pink"),
        "#7F8C8D": String(localized: "Gray"), "#8D6E4A": String(localized: "Brown"),
    ]
}

private struct DeleteCategoryView: View {
    let viewModel: CategoriesViewModel
    let category: TrackerCategory

    @Environment(\.dismiss) private var dismiss
    @State private var replacementId: UUID?

    var body: some View {
        let count = viewModel.trackerCounts[category.id] ?? 0
        let others = viewModel.others(than: category)
        NavigationStack {
            Form {
                Section {
                    if count > 0 {
                        Picker("Move Them To", selection: $replacementId) {
                            ForEach(others, id: \.id) { other in
                                Label(other.name, systemImage: SymbolName.drawable(other.iconName)).tag(Optional(other.id))
                            }
                        }
                        .pickerStyle(.navigationLink)
                    }
                    Button("Delete Category", role: .destructive) {
                        let replacement = others.first { $0.id == replacementId }
                        dismiss()
                        viewModel.delete(category, movingTrackersTo: replacement)
                    }
                } header: {
                    Text(category.name)
                } footer: {
                    if count > 0 {
                        Text("\(count) trackers are in this category, counting archived ones. They keep their history.")
                    }
                }
            }
            .navigationTitle("Delete Category")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .onAppear { if replacementId == nil { replacementId = others.first?.id } }
    }
}
