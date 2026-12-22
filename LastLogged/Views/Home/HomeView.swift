import SwiftUI
import SwiftData
import UIKit

struct HomeView: View {
    @Environment(\.modelContext) private var modelContext
    @State private var viewModel: HomeViewModel?
    @State private var sheet: HomeSheet?
    @State private var reminders = NotificationService.shared
    @State private var itemToArchive: TrackerItem?
    @State private var showArchiveConfirmation = false
    @State private var toastInfo: HomeViewModel.LogUndoInfo?
    @State private var toastDismissTask: Task<Void, Never>?
    @State private var account = SupabaseService.shared
    @State private var deepLinkedItem: TrackerItem?
    @State private var deepLinkRouter = DeepLinkRouter.shared
    @AppStorage("widgetPromptDismissed") private var widgetPromptDismissed = false

    var body: some View {
        NavigationStack {
            Group {
                if let viewModel {
                    if viewModel.trackerItems.isEmpty {
                        emptyStateView
                    } else {
                        trackerListView(viewModel: viewModel)
                    }
                } else {
                    ProgressView()
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) { accountNotice }
            .navigationTitle("Last Logged")
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button {
                        sheet = .settings
                    } label: {
                        Image(systemName: "gearshape")
                    }
                    .accessibilityLabel("Settings")
                    .accessibilityHint("Open app settings")
                }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button {
                            sheet = viewModel?.canCreateTracker == true ? .newTracker : .paywall
                        } label: {
                            Label("New Tracker", systemImage: "plus")
                        }
                        Button {
                            sheet = viewModel?.canCreateTracker == true ? .templates : .paywall
                        } label: {
                            Label("Add from Templates", systemImage: "list.bullet.rectangle")
                        }
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("Add tracker")
                    .accessibilityHint("Create a new tracker or add from templates")
                }
            }
            // Programmatic destination for deep links. The tap-through
            // NavigationLinks in the list stay as they are.
            .navigationDestination(item: $deepLinkedItem) { item in
                TrackerDetailView(item: item)
            }
        }
        .onAppear {
            if viewModel == nil {
                viewModel = HomeViewModel(modelContext: modelContext)
            }
            resolvePendingDeepLink()
        }
        .onChange(of: deepLinkRouter.pendingTarget) { _, _ in
            resolvePendingDeepLink()
        }
        .sheet(item: $sheet) { sheet in
            if let viewModel { content(of: sheet, viewModel: viewModel) }
        }
        .onChange(of: sheet) { old, new in
            // Adding a tracker is what makes reminders and the widget worth offering.
            if new == nil, old == .newTracker || old == .templates { offerSomething() }
        }
        .onChange(of: reminders.shouldOffer, initial: true) { offerSomething() }
        .confirmationDialog("Archive Tracker?", isPresented: $showArchiveConfirmation, presenting: itemToArchive) { item in
            Button("Archive", role: .destructive) {
                viewModel?.archiveItem(item)
            }
        } message: { item in
            Text("'\(item.name)' will be hidden from your home list.")
        }
        .overlay(alignment: .bottom) {
            if let error = viewModel?.lastError {
                errorBanner(error)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            } else if toastInfo != nil {
                toastView
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.3), value: toastInfo != nil)
    }

    // MARK: - Sheets

    /// One sheet at a time: two modifiers asking at once means one is dropped.
    private enum HomeSheet: Identifiable, Hashable {
        case newTracker, templates, paywall, settings, account, widgetPrompt, reminderOffer
        case edit(TrackerItem)
        case quickLog(TrackerItem)

        var id: Self { self }
    }

    @ViewBuilder
    private func content(of sheet: HomeSheet, viewModel: HomeViewModel) -> some View {
        switch sheet {
        case .newTracker: AddTrackerView(viewModel: viewModel)
        case .edit(let item): AddTrackerView(viewModel: viewModel, editingItem: item)
        case .templates: TemplatePickerView(viewModel: viewModel)
        case .paywall: PaywallView()
        case .settings: SettingsView()
        case .account: AuthView()
        case .widgetPrompt: WidgetPromptView()
        case .reminderOffer: ReminderOfferView()
        case .quickLog(let item):
            QuickLogSheet(item: item) { completedAt, notes in
                showToast(info: viewModel.logCompletion(for: item, completedAt: completedAt, notes: notes))
                LiveActivityManager.startLogActivity(trackerName: item.name, iconName: item.iconName)
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
    }

    /// Each offer is made once, and never two in a row.
    private func offerSomething() {
        Task { @MainActor in
            // Another sheet may still be on its way out.
            try? await Task.sleep(for: .seconds(0.6))
            guard sheet == nil, let viewModel else { return }
            if reminders.shouldOffer {
                reminders.markOffered()
                sheet = .reminderOffer
            } else if viewModel.trackerItems.count >= 3, !widgetPromptDismissed {
                widgetPromptDismissed = true
                sheet = .widgetPrompt
            }
        }
    }

    // MARK: - Empty State

    private var emptyStateView: some View {
        VStack(spacing: 20) {
            ZStack {
                Circle()
                    .fill(Color.accentColor.opacity(0.15))
                    .frame(width: 120, height: 120)
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 54, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .accessibilityHidden(true)
            }
            .padding(.bottom, 4)

            Text("Start Tracking What Matters")
                .font(.title2.bold())
                .multilineTextAlignment(.center)

            Text("Add your first tracker and never forget the small things again.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)

            VStack(spacing: 10) {
                Button {
                    sheet = .newTracker
                } label: {
                    Label("Add Your First Tracker", systemImage: "plus.circle.fill")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .accessibilityHint("Create a custom tracker")

                Button {
                    sheet = .templates
                } label: {
                    Label("Browse Templates", systemImage: "list.bullet.rectangle")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .accessibilityHint("Choose from pre-built tracker templates")
            }
            .padding(.horizontal, 40)
            .padding(.top, 8)
        }
        .padding()
        .accessibilityElement(children: .contain)
    }

    // MARK: - Deep Links

    /// Resolves a pending deep link against the local store. A tracker that was
    /// deleted (or never existed — links are user-shareable) simply leaves the
    /// user on Home rather than pushing an empty detail screen.
    private func resolvePendingDeepLink() {
        guard let target = deepLinkRouter.consume() else { return }

        switch target {
        case .home:
            deepLinkedItem = nil
        case .trackerDetail(let id):
            deepLinkedItem = try? TrackerStore.tracker(id: id, in: modelContext)
        }
    }

    // MARK: - Tracker List

    private func trackerListView(viewModel: HomeViewModel) -> some View {
        List {
            ForEach(viewModel.groups) { group in
                Section {
                    ForEach(group.items, id: \.id) { item in
                        NavigationLink {
                            TrackerDetailView(item: item)
                        } label: {
                            TrackerRowView(item: item) {
                                logItem(item)
                            }
                        }
                        .simultaneousGesture(
                            LongPressGesture(minimumDuration: 0.4)
                                .onEnded { _ in
                                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                    sheet = .quickLog(item)
                                }
                        )
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                itemToArchive = item
                                showArchiveConfirmation = true
                            } label: {
                                Label("Archive", systemImage: "archivebox")
                            }
                        }
                        .contextMenu {
                            Button {
                                sheet = .edit(item)
                            } label: {
                                Label("Edit", systemImage: "pencil")
                            }
                            Button(role: .destructive) {
                                itemToArchive = item
                                showArchiveConfirmation = true
                            } label: {
                                Label("Archive", systemImage: "archivebox")
                            }
                        }
                    }
                } header: {
                    if let category = group.category {
                        Label(category.name, systemImage: category.iconName)
                            .font(.headline)
                            .foregroundStyle(Color(hex: category.colorHex) ?? .primary)
                    } else {
                        Label("Uncategorized", systemImage: "tray")
                            .font(.headline)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    // MARK: - Log & Undo

    private func logItem(_ item: TrackerItem) {
        guard let viewModel else { return }
        let generator = UIImpactFeedbackGenerator(style: .medium)
        generator.impactOccurred()
        let info = viewModel.logCompletion(for: item)
        showToast(info: info)
        LiveActivityManager.startLogActivity(trackerName: item.name, iconName: item.iconName)
    }

    private func showToast(info: HomeViewModel.LogUndoInfo) {
        toastDismissTask?.cancel()
        withAnimation {
            toastInfo = info
        }
        toastDismissTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled {
                dismissToast()
            }
        }
    }

    private func dismissToast() {
        withAnimation {
            toastInfo = nil
        }
        toastDismissTask?.cancel()
        toastDismissTask = nil
    }

    // MARK: - Error Banner

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.white)
                .accessibilityHidden(true)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.white)
            Spacer()
            Button {
                viewModel?.lastError = nil
            } label: {
                Image(systemName: "xmark")
                    .foregroundStyle(.white.opacity(0.8))
            }
            .accessibilityLabel("Dismiss error")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(.red, in: RoundedRectangle(cornerRadius: 12))
        .shadow(radius: 4, y: 2)
        .padding(.horizontal, 16)
        .padding(.bottom, 16)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Error: \(message)")
    }

    // MARK: - Account Notice

    @ViewBuilder
    private var accountNotice: some View {
        if account.accountConflict != nil {
            AccountNoticeBar(
                title: "Finish signing in",
                message: "This device still has unsynced changes from another account.",
                actionTitle: "Review",
                onAction: { sheet = .account }
            )
        } else if account.showsExpiryNotice {
            AccountNoticeBar(
                title: "You've been signed out",
                message: "Sign in again to keep backing up. Everything on this device is still here.",
                actionTitle: "Sign In",
                onAction: { sheet = .account },
                onDismiss: { account.dismissExpiryNotice() }
            )
        }
    }

    // MARK: - Toast View

    private var toastView: some View {
        HStack(spacing: 12) {
            Text("Logged!")
                .fontWeight(.medium)
                .accessibilityHidden(true)
            Button("Undo") {
                if let toastInfo {
                    viewModel?.undoLog(toastInfo)
                }
                dismissToast()
            }
            .fontWeight(.semibold)
            .accessibilityLabel("Undo log")
            .accessibilityHint("Double-tap to undo the last log entry")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .shadow(radius: 4, y: 2)
        .padding(.bottom, 16)
        .onAppear {
            UIAccessibility.post(notification: .announcement, argument: "Completion logged")
        }
    }
}

// MARK: - Tracker Row

struct TrackerRowView: View {
    let item: TrackerItem
    let onLog: () -> Void
    @State private var isLogging = false

    private static let relativeFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return formatter
    }()

    var body: some View {
        HStack {
            Image(systemName: item.iconName)
                .foregroundStyle(Color.accentColor)
                .frame(width: 28)
                .accessibilityHidden(true)

            Text(item.name)

            Spacer()

            Text(elapsedTimeText)
                .foregroundStyle(urgencyColor)
                .font(.subheadline)

            Button {
                guard !isLogging else { return }
                isLogging = true
                onLog()
                // Brief visual feedback before resetting
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(400))
                    isLogging = false
                }
            } label: {
                if isLogging {
                    ProgressView()
                        .font(.title2)
                } else {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.title2)
                        .foregroundStyle(.green)
                }
            }
            .buttonStyle(.plain)
            .disabled(isLogging)
            .frame(minWidth: 44, minHeight: 44)
            .accessibilityLabel("Log \(item.name)")
            .accessibilityHint("Double-tap to log completion now")
        }
        .accessibilityElement(children: .combine)
    }

    private var elapsedTimeText: String {
        guard let lastCompleted = item.lastCompletedAt else {
            return "Never logged"
        }
        return Self.relativeFormatter.localizedString(for: lastCompleted, relativeTo: Date())
    }

    private var urgencyColor: Color {
        guard let lastCompleted = item.lastCompletedAt else {
            return item.reminderIntervalDays != nil ? .red : .secondary
        }
        guard let interval = item.reminderIntervalDays, interval > 0 else {
            return .secondary
        }
        let elapsed = Date().timeIntervalSince(lastCompleted)
        let intervalSeconds = Double(interval) * 86400
        let ratio = elapsed / intervalSeconds

        if ratio > 1.0 {
            return .red
        } else if ratio >= 0.75 {
            return .yellow
        } else {
            return .green
        }
    }
}

// MARK: - Color from Hex

extension Color {
    init?(hex: String) {
        var hexSanitized = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        hexSanitized = hexSanitized.replacingOccurrences(of: "#", with: "")

        guard hexSanitized.count == 6 else { return nil }

        var rgb: UInt64 = 0
        guard Scanner(string: hexSanitized).scanHexInt64(&rgb) else { return nil }

        self.init(
            red: Double((rgb & 0xFF0000) >> 16) / 255.0,
            green: Double((rgb & 0x00FF00) >> 8) / 255.0,
            blue: Double(rgb & 0x0000FF) / 255.0
        )
    }
}

#Preview {
    HomeView()
        .modelContainer(for: [TrackerItem.self, CompletionLog.self, TrackerCategory.self], inMemory: true)
}
