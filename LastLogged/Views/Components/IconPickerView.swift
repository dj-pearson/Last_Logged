import SwiftUI

struct IconPickerView: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var selectedIcon: String
    @State private var query = ""
    @ScaledMetric(relativeTo: .title2) private var cell: CGFloat = 52

    private var groups: [TrackerIcon.Group] {
        let query = query.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return TrackerIcon.groups }
        return TrackerIcon.groups.compactMap { group in
            let icons = group.title.localizedStandardContains(query)
                ? group.icons : group.icons.filter { $0.name.localizedStandardContains(query) }
            return icons.isEmpty ? nil : TrackerIcon.Group(title: group.title, icons: icons)
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 20) {
                    ForEach(groups) { group in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(group.title)
                                .font(.headline)
                                .accessibilityAddTraits(.isHeader)
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: cell), spacing: 8)], spacing: 8) {
                                ForEach(group.icons) { icon in button(icon) }
                            }
                        }
                    }
                }
                .padding()
            }
            .overlay { if groups.isEmpty { ContentUnavailableView.search(text: query) } }
            .searchable(text: $query, prompt: "Search icons")
            .navigationTitle("Choose Icon")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }

    private func button(_ icon: TrackerIcon) -> some View {
        let isSelected = selectedIcon == icon.symbol
        return Button {
            selectedIcon = icon.symbol
            dismiss()
        } label: {
            Image(systemName: SymbolName.drawable(icon.symbol))
                .font(.title2)
                .foregroundStyle(isSelected ? Color(.systemBackground) : .primary)
                .frame(width: cell, height: cell)
                .background(
                    isSelected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.clear),
                    in: RoundedRectangle(cornerRadius: 12)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(icon.name)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// The form row that opens the picker.
struct IconPickerRow: View {
    @Binding var selectedIcon: String
    @State private var isPicking = false

    var body: some View {
        Button { isPicking = true } label: {
            LabeledContent {
                HStack(spacing: 8) {
                    Text(TrackerIcon.name(for: selectedIcon)).foregroundStyle(Color(.secondaryLabel))
                    Image(systemName: SymbolName.drawable(selectedIcon)).foregroundStyle(Color.accentColor)
                }
            } label: {
                Text("Icon").foregroundStyle(Color.primary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Icon")
        .accessibilityValue(TrackerIcon.name(for: selectedIcon))
        .accessibilityAddTraits(.isButton)
        .sheet(isPresented: $isPicking) { IconPickerView(selectedIcon: $selectedIcon) }
    }
}
