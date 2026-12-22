import SwiftData
import SwiftUI

struct HomeView: View {
    @Environment(\.modelContext) private var modelContext
    @State private var viewModel: HomeViewModel?
    @State private var sheet: HomeSheet?
    @State private var selection: UUID?
    @State private var columns = NavigationSplitViewVisibility.all
    @State private var isSearching = false
    @State private var reminders = NotificationService.shared
    @State private var account = SupabaseService.shared
    @State private var deepLinkRouter = DeepLinkRouter.shared
    @AppStorage("widgetPromptDismissed") private var widgetPromptDismissed = false

    init(viewModel: HomeViewModel? = nil, selection: UUID? = nil) {
        _viewModel = State(initialValue: viewModel)
        _selection = State(initialValue: selection)
    }

    var body: some View {
        // Two columns on iPad, one stack on iPhone.
        NavigationSplitView(columnVisibility: $columns) {
            Group {
                if let viewModel {
                    sidebar(viewModel: viewModel)
                } else {
                    ProgressView()
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) { accountNotice }
            .navigationTitle("Last Logged")
            .navigationSplitViewColumnWidth(min: 320, ideal: 380, max: 460)
            .toolbar { toolbar }
        } detail: {
            NavigationStack { detail }
        }
        .navigationSplitViewStyle(.balanced)
        .background { shortcuts }
        .toasts(viewModel?.actions.toasts)
        .onAppear {
            if viewModel == nil {
                viewModel = HomeViewModel(modelContext: modelContext)
            }
            resolvePendingDeepLink()
        }
        .onChange(of: deepLinkRouter.pendingTarget) { _, _ in
            resolvePendingDeepLink()
        }
        .onChange(of: viewModel?.trackerItems.map(\.id)) {
            // Archived, deleted here or on another device, or signed out.
            guard let selection, let items = viewModel?.trackerItems else { return }
            if !items.contains(where: { $0.id == selection }) { self.selection = nil }
        }
        .sheet(item: $sheet) { sheet in
            if let viewModel { content(of: sheet, viewModel: viewModel) }
        }
        .onChange(of: sheet) { old, new in
            // Adding a tracker is what makes reminders and the widget worth offering.
            if new == nil, old == .newTracker || old == .templates { offerSomething() }
        }
        .onChange(of: reminders.shouldOffer, initial: true) { offerSomething() }
    }

    @ViewBuilder
    private var detail: some View {
        if let viewModel, let item = viewModel.tracker(id: selection) {
            TrackerDetailView(item: item, actions: viewModel.actions) { selection = nil }
                .id(item.id)
        } else {
            ContentUnavailableView {
                Label("No Tracker Selected", systemImage: "checkmark.circle")
            } description: {
                Text("Pick one from the list to see its history.")
            }
        }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button("Settings", systemImage: "gearshape") { sheet = .settings }
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            if let viewModel, !viewModel.trackerItems.isEmpty { arrangeMenu(viewModel: viewModel) }
            Menu("Add Tracker", systemImage: "plus") {
                Button("New Tracker", systemImage: "plus") { open(.newTracker) }
                Button("Add from Templates", systemImage: "list.bullet.rectangle") { open(.templates) }
            }
        }
    }

    private func arrangeMenu(viewModel: HomeViewModel) -> some View {
        @Bindable var viewModel = viewModel
        return Menu {
            Picker("Sort By", selection: $viewModel.sort) {
                ForEach(HomeSort.allCases) { Text($0.title).tag($0) }
            }
            Picker("Show", selection: $viewModel.filter) {
                ForEach(HomeFilter.allCases) { Text($0.title).tag($0) }
            }
        } label: {
            Label(
                "Sort and Filter",
                systemImage: viewModel.filter == .all
                    ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill"
            )
        }
        .accessibilityValue(viewModel.filter == .all ? viewModel.sort.title : viewModel.filter.title)
    }

    /// The plan is checked before a form is filled in, not after.
    private func open(_ form: HomeSheet) {
        sheet = viewModel?.canCreateTracker == true ? form : .paywall
    }

    /// Listed by iPadOS while Command is held. The visible controls sit in menus and
    /// lists, where a shortcut wouldn't be found.
    private var shortcuts: some View {
        Group {
            Button("New Tracker") { open(.newTracker) }.keyboardShortcut("n")
            Button("Search") { isSearching = true }.keyboardShortcut("f")
            Button("Settings") { sheet = .settings }.keyboardShortcut(",")
            Button("Sync Now") { account.syncNow() }.keyboardShortcut("r")
            Button("Log Selected Tracker") { withSelection { viewModel?.logCompletion(for: $0) } }
                .keyboardShortcut("l")
            Button("Log with Date and Notes") { withSelection { sheet = .quickLog($0) } }
                .keyboardShortcut("l", modifiers: [.command, .shift])
            Button("Edit Selected Tracker") { withSelection { sheet = .edit($0) } }
                .keyboardShortcut("e")
        }
        .opacity(0)
        .accessibilityHidden(true)
    }

    private func withSelection(_ action: (TrackerItem) -> Void) {
        if let item = viewModel?.tracker(id: selection) { action(item) }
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
                viewModel.logCompletion(for: item, completedAt: completedAt, notes: notes) != nil
            }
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

    // MARK: - Deep Links

    /// Resolves a pending deep link against the local store. A tracker that was
    /// deleted, or never existed (links are user-shareable), simply leaves the user
    /// on Home rather than pushing an empty detail screen.
    private func resolvePendingDeepLink() {
        guard let viewModel, let target = deepLinkRouter.consume() else { return }
        switch target {
        case .home:
            selection = nil
        case .trackerDetail(let id):
            sheet = nil
            selection = viewModel.tracker(id: id)?.id
        case .premium:
            sheet = .paywall
        }
    }

    // MARK: - List

    @ViewBuilder
    private func sidebar(viewModel: HomeViewModel) -> some View {
        if viewModel.trackerItems.isEmpty {
            HomeEmptyView(
                error: viewModel.lastError,
                onNewTracker: { open(.newTracker) },
                onTemplates: { open(.templates) }
            )
        } else {
            list(viewModel: viewModel)
        }
    }

    private func list(viewModel: HomeViewModel) -> some View {
        @Bindable var viewModel = viewModel
        let sections = viewModel.sections
        return List(selection: $selection) {
            if let error = viewModel.lastError {
                Section { ErrorNotice(message: error) { viewModel.lastError = nil } }
            }
            if let summary = viewModel.summary {
                Section {
                    Text(summary)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
                }
            }
            ForEach(sections) { group in
                Section {
                    ForEach(group.items, id: \.id) { item in
                        row(item, in: group, viewModel: viewModel)
                    }
                    .onMove(perform: viewModel.canReorder
                        ? { viewModel.move(in: group, from: $0, to: $1) } : nil)
                } header: {
                    if viewModel.sort == .manual { CategoryHeader(category: group.category) }
                }
            }
            if !sections.isEmpty, account.isSignedIn {
                Section {
                } footer: {
                    Label(account.statusText, systemImage: account.statusIcon)
                        .font(.footnote)
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(.compact)
        .searchable(text: $viewModel.query, isPresented: $isSearching, prompt: "Search trackers")
        .refreshable {
            viewModel.reload()
            await account.sync()
        }
        .overlay {
            if sections.isEmpty { noResults(viewModel: viewModel) }
        }
    }

    private func row(_ item: TrackerItem, in group: TrackerGroup, viewModel: HomeViewModel) -> some View {
        NavigationLink(value: item.id) {
            TrackerRowView(
                item: item,
                category: viewModel.category(of: item),
                now: viewModel.now,
                showsCategory: viewModel.sort != .manual
            ) { viewModel.logCompletion(for: item) }
        }
        .swipeActions(edge: .leading) {
            Button("Log", systemImage: "checkmark.circle") { viewModel.logCompletion(for: item) }
                .tint(Color.accentColor)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button("Archive", systemImage: "archivebox") { viewModel.actions.archive(item) }
                .tint(.gray)
        }
        .contextMenu { menu(for: item, viewModel: viewModel) }
        .accessibilityIdentifier("tracker-row")
        .accessibilityAction(named: "Log now") { viewModel.logCompletion(for: item) }
        .accessibilityAction(named: "Log with date and notes") { sheet = .quickLog(item) }
        .accessibilityAction(named: "Edit") { sheet = .edit(item) }
        .accessibilityAction(named: "Archive") { viewModel.actions.archive(item) }
        .accessibilityActions {
            if let up = viewModel.moveAction(item, in: group, by: -1) { Button("Move up", action: up) }
            if let down = viewModel.moveAction(item, in: group, by: 1) { Button("Move down", action: down) }
        }
    }

    @ViewBuilder
    private func menu(for item: TrackerItem, viewModel: HomeViewModel) -> some View {
        Button("Log Now", systemImage: "checkmark.circle") { viewModel.logCompletion(for: item) }
        Button("Log with Date and Notes", systemImage: "calendar.badge.plus") { sheet = .quickLog(item) }
        Divider()
        Button("Edit", systemImage: "pencil") { sheet = .edit(item) }
        Button("Archive", systemImage: "archivebox") { viewModel.actions.archive(item) }
    }

    @ViewBuilder
    private func noResults(viewModel: HomeViewModel) -> some View {
        if !viewModel.query.trimmingCharacters(in: .whitespaces).isEmpty {
            ContentUnavailableView {
                Label("No Results", systemImage: "magnifyingglass")
            } description: {
                Text("No tracker matches \u{201C}\(viewModel.query)\u{201D}.") // real quotes: this is prose
            } actions: {
                if viewModel.filter != .all { showAll(viewModel: viewModel) }
            }
        } else {
            ContentUnavailableView {
                Label(viewModel.filter == .overdue ? "Nothing Is Overdue" : "Nothing Is Due Soon", systemImage: "checkmark.circle")
            } actions: {
                showAll(viewModel: viewModel)
            }
        }
    }

    private func showAll(viewModel: HomeViewModel) -> some View {
        Button("Show All Trackers") { viewModel.filter = .all }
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
}

// MARK: - Empty

private struct HomeEmptyView: View {
    let error: String?
    let onNewTracker: () -> Void
    let onTemplates: () -> Void

    var body: some View {
        // Scrolls, because at large text sizes this is taller than a phone.
        ScrollView {
            VStack(spacing: 20) {
                if let error {
                    Text(error).foregroundStyle(UrgencyLevel.overdue.color)
                }
                Image(systemName: "clock.badge.checkmark")
                    .font(.system(size: 64))
                    .foregroundStyle(Color.accentColor)
                    .accessibilityHidden(true)
                VStack(spacing: 8) {
                    Text("Nothing tracked yet")
                        .font(.title2.bold())
                        .accessibilityAddTraits(.isHeader)
                    Text("Add something you do now and then, like changing the air filter. Log it when it's done, and you'll always know how long it's been.")
                        .foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.center)
                VStack(spacing: 8) {
                    Button(action: onNewTracker) {
                        Text("Add a Tracker").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.primary)
                    Button("Browse Templates", action: onTemplates).frame(minHeight: 44)
                }
                .frame(maxWidth: 360)
            }
            .frame(maxWidth: 480)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 24)
            .padding(.vertical, 60)
        }
    }
}

#Preview {
    HomeView()
        .modelContainer(for: [TrackerItem.self, CompletionLog.self, TrackerCategory.self], inMemory: true)
}
