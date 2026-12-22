import SwiftData
import SwiftUI

struct ArchiveView: View {
    @Environment(\.modelContext) private var modelContext
    @State private var viewModel: ArchiveViewModel?
    @State private var deleting: TrackerItem?

    var body: some View {
        Group {
            if let viewModel {
                if viewModel.items.isEmpty, viewModel.lastError == nil {
                    ContentUnavailableView {
                        Label("No Archived Trackers", systemImage: "archivebox")
                    } description: {
                        Text("Archive a tracker you're done with for now. It keeps its history, and you can bring it back from here.")
                    }
                } else {
                    list(viewModel: viewModel)
                }
            } else {
                ProgressView() // an empty Group would never appear, and so never load
            }
        }
        .navigationTitle("Archived Trackers")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if viewModel == nil { viewModel = ArchiveViewModel(modelContext: modelContext) }
        }
    }

    private func list(viewModel: ArchiveViewModel) -> some View {
        @Bindable var viewModel = viewModel
        return List {
            if let error = viewModel.lastError {
                ErrorNotice(message: error) { viewModel.lastError = nil }
            }
            Section {
                ForEach(viewModel.items, id: \.id) { item in row(item, viewModel: viewModel) }
            } footer: {
                Text("Archived trackers keep their history but send no reminders and don't count towards your plan.")
            }
        }
        .sheet(isPresented: $viewModel.needsPremium) { PaywallView() }
        .confirmationDialog(
            "Delete \(deleting?.name ?? "")?",
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            titleVisibility: .visible,
            presenting: deleting
        ) { item in
            Button("Delete Permanently", role: .destructive) { viewModel.deletePermanently(item) }
        } message: { _ in
            Text("Its whole history goes with it, on every device you sync. This can't be undone.")
        }
    }

    private func row(_ item: TrackerItem, viewModel: ArchiveViewModel) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                IconTile(iconName: item.iconName, colorHex: nil)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name).font(.body.weight(.medium))
                    Text(item.lastCompletedAt == nil
                        ? ElapsedText.string(since: nil)
                        : String(localized: "Last logged \(ElapsedText.string(since: item.lastCompletedAt))"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .combine)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 24) { buttons(item, viewModel: viewModel) }
                VStack(alignment: .leading, spacing: 4) { buttons(item, viewModel: viewModel) }
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private func buttons(_ item: TrackerItem, viewModel: ArchiveViewModel) -> some View {
        Button("Restore") { viewModel.restore(item) }
            .buttonStyle(.borderless)
            .frame(minHeight: 44)
            .accessibilityLabel("Restore \(item.name)")
        Button(role: .destructive) { deleting = item } label: {
            Text("Delete Permanently").multilineTextAlignment(.leading)
        }
            .buttonStyle(.borderless)
            .foregroundStyle(UrgencyLevel.overdue.color)
            .frame(minHeight: 44)
            .accessibilityLabel("Delete \(item.name) permanently")
    }
}
