import SwiftData
import SwiftUI

struct TrackerDetailView: View {
    let item: TrackerItem
    private let actions: TrackerActions?
    /// Clears the selection in the list, so the next tracker can be opened.
    private let onClose: (() -> Void)?

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var viewModel: TrackerDetailViewModel?
    @State private var reminders = NotificationService.shared
    @State private var sheet: DetailSheet?
    @State private var isConfirmingDelete = false

    init(item: TrackerItem, actions: TrackerActions? = nil, onClose: (() -> Void)? = nil) {
        self.item = item
        self.actions = actions
        self.onClose = onClose
    }

    private enum DetailSheet: Identifiable {
        case edit, log, paywall
        case editLog(CompletionLog)

        var id: String {
            switch self {
            case .edit: return "edit"
            case .log: return "log"
            case .paywall: return "paywall"
            case .editLog(let log): return log.id.uuidString
            }
        }
    }

    var body: some View {
        if viewModel?.isGone == true {
            // Deleted, or signed out. Its fields can't be read.
            Color.clear.onAppear(perform: close)
        } else {
            details
        }
    }

    private func close() {
        if let onClose { onClose() } else { dismiss() }
    }

    private var details: some View {
        List {
            if let viewModel {
                statusSection(viewModel: viewModel)
                if viewModel.stats.total > 0 { statsSection(viewModel: viewModel) }
                historySection(viewModel: viewModel)
                reminderSection
                removalSection(viewModel: viewModel)
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(item.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Edit") { sheet = .edit }
                    .accessibilityLabel("Edit tracker")
            }
        }
        .onAppear {
            if viewModel == nil {
                viewModel = TrackerDetailViewModel(modelContext: modelContext, item: item, actions: actions)
            }
        }
        .sheet(item: $sheet) { sheet in content(of: sheet) }
        .confirmationDialog(
            "Delete \(item.name)?", isPresented: $isConfirmingDelete, titleVisibility: .visible
        ) {
            Button("Delete Tracker and History", role: .destructive) {
                viewModel?.actions.deletePermanently(item)
            }
        } message: {
            Text("Its whole history goes with it, on every device you sync. This can't be undone.")
        }
    }

    @ViewBuilder
    private func content(of sheet: DetailSheet) -> some View {
        switch sheet {
        case .edit:
            EditTrackerSheet(item: item, modelContext: modelContext)
        case .paywall:
            PaywallView()
        case .log:
            QuickLogSheet(item: item) { completedAt, notes in
                viewModel?.actions.log(item, at: completedAt, notes: notes) != nil
            }
        case .editLog(let log):
            QuickLogSheet(item: item, editing: log) { completedAt, notes in
                viewModel?.actions.edit(log, completedAt: completedAt, notes: notes) ?? false
            }
        }
    }

    // MARK: - Status

    private func statusSection(viewModel: TrackerDetailViewModel) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 16) {
                let layout = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
                    : AnyLayout(HStackLayout(alignment: .top, spacing: 14))
                layout {
                    IconTile(iconName: item.iconName, colorHex: viewModel.category?.colorHex)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(ElapsedText.string(since: item.lastCompletedAt, now: viewModel.now))
                            .font(.title2.bold())
                            .accessibilityAddTraits(.isHeader)
                        StatusLabel(due: viewModel.due)
                            .font(.subheadline.weight(.medium))
                    }
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) { logButtons(viewModel: viewModel) }
                    VStack(spacing: 10) { logButtons(viewModel: viewModel) }
                }
            }
            .padding(.vertical, 8)
        }
    }

    @ViewBuilder
    private func logButtons(viewModel: TrackerDetailViewModel) -> some View {
        Button { viewModel.actions.log(item) } label: {
            Text("Log Now").frame(maxWidth: .infinity)
        }
        .buttonStyle(.primary)
        Button { sheet = .log } label: {
            Text("Date or Notes")
                .fontWeight(.semibold)
                .frame(maxWidth: .infinity, minHeight: 50)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 14))
    }

    // MARK: - Stats

    private func statsSection(viewModel: TrackerDetailViewModel) -> some View {
        let stats = viewModel.stats
        return Section {
            if let dueOn = viewModel.due.dueOn {
                LabeledContent("Next due", value: dueOn.formatted(date: .abbreviated, time: .omitted))
            }
            LabeledContent("Times logged", value: stats.total.formatted())
            LabeledContent("Usual gap") {
                if let average = stats.averageDays {
                    Text("\(average) days")
                } else {
                    Text("After two logs")
                }
            }
            LabeledContent("On-time streak", value: stats.streak.formatted())
            if stats.gaps.count >= 2 {
                IntervalChart(gaps: stats.gaps, targetDays: item.reminderIntervalDays)
            }
        } header: {
            Text("Overview")
        } footer: {
            Text("The streak counts logs in a row that came within one and a half times the interval.")
        }
    }

    // MARK: - History

    private func historySection(viewModel: TrackerDetailViewModel) -> some View {
        Section("History") {
            if let error = viewModel.loadError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(UrgencyLevel.overdue.color)
            } else if viewModel.completionLogs.isEmpty {
                Text("Nothing logged yet.")
                    .foregroundStyle(.secondary)
            }
            ForEach(viewModel.completionLogs, id: \.id) { log in
                Button { sheet = .editLog(log) } label: { HistoryRow(log: log, now: viewModel.now) }
                    .buttonStyle(.plain)
                    .accessibilityHint("Edits the date and notes")
                    .accessibilityIdentifier("history-row")
                    .swipeActions(allowsFullSwipe: false) {
                        Button("Delete", systemImage: "trash", role: .destructive) { viewModel.actions.delete(log) }
                    }
                    .contextMenu {
                        Button("Edit", systemImage: "pencil") { sheet = .editLog(log) }
                        Button("Delete", systemImage: "trash", role: .destructive) { viewModel.actions.delete(log) }
                    }
            }
            if viewModel.hiddenLogCount > 0 {
                Button { sheet = .paywall } label: {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("See Full History")
                            Text("\(viewModel.hiddenLogCount) older entries are kept for you. Premium shows them.")
                                .font(.subheadline)
                                .foregroundStyle(Color(.secondaryLabel))
                        }
                    } icon: {
                        Image(systemName: "lock")
                    }
                }
            }
        }
    }

    // MARK: - Reminder

    private var reminderSection: some View {
        Section("Reminder") {
            LabeledContent("Interval", value: ReminderInterval.text(days: item.reminderIntervalDays))
            if item.reminderIntervalDays != nil {
                Toggle("Remind Me on This Device", isOn: Binding(
                    get: { !reminders.mutedIds.contains(item.id) },
                    set: { reminders.setMuted(!$0, trackerId: item.id) }
                ))
                .tint(Color.accentColor)
            }
        }
    }

    // MARK: - Archive and delete

    private func removalSection(viewModel: TrackerDetailViewModel) -> some View {
        Section {
            // A link can open one that is in the archive already.
            if !item.isArchived {
                Button("Archive", systemImage: "archivebox") {
                    viewModel.actions.archive(item)
                    if item.isArchived { close() }
                }
            }
            Button("Delete", systemImage: "trash", role: .destructive) { isConfirmingDelete = true }
                .foregroundStyle(UrgencyLevel.overdue.color)
        } footer: {
            Text("An archived tracker keeps its history but sends no reminders and doesn't count towards your plan. Find it again in Settings.")
        }
    }
}

private struct HistoryRow: View {
    let log: CompletionLog
    let now: Date

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(log.completedAt.formatted(date: .abbreviated, time: .shortened))
                Text(ElapsedText.string(since: log.completedAt, now: now))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if let notes = log.notes, !notes.isEmpty {
                    Text(notes)
                        .font(.subheadline)
                        .padding(.top, 2)
                }
            }
            Spacer(minLength: 8)
            Image(systemName: "pencil")
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Edit

private struct EditTrackerSheet: View {
    let item: TrackerItem
    let modelContext: ModelContext

    @State private var viewModel: HomeViewModel?

    var body: some View {
        Group {
            if let viewModel {
                AddTrackerView(viewModel: viewModel, editingItem: item)
            } else {
                ProgressView()
            }
        }
        .onAppear {
            if viewModel == nil {
                viewModel = HomeViewModel(modelContext: modelContext)
            }
        }
    }
}

#Preview {
    NavigationStack {
        TrackerDetailView(item: TrackerItem(
            name: "Oil Change",
            categoryId: UUID(),
            reminderIntervalDays: 90,
            iconName: "car.fill"
        ))
    }
    .modelContainer(for: [TrackerItem.self, CompletionLog.self, TrackerCategory.self], inMemory: true)
}
