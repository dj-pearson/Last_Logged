import AuthenticationServices
import StoreKit
import SwiftUI
import SwiftData
import UIKit
import UniformTypeIdentifiers

struct SettingsView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.authorizationController) private var authorizationController
    @State private var viewModel: SettingsViewModel?
    @State private var isManagingSubscription = false
    @State private var isImporting = false
    @State private var isChoosingExport = false
    @State private var reminders = NotificationService.shared
    @State private var analytics = AnalyticsService.shared
    @State private var lock = BiometricService.shared
    @State private var isConfirmingSignOut = false

    var body: some View {
        NavigationStack {
            Group {
                if let viewModel {
                    settingsForm(viewModel: viewModel)
                } else {
                    ProgressView()
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .onAppear {
            if viewModel == nil {
                viewModel = SettingsViewModel(modelContext: modelContext)
            }
        }
        .task { await RevenueCatService.shared.refreshStore() }
        .sheet(isPresented: Binding(
            get: { viewModel?.showingAuth ?? false },
            set: { viewModel?.showingAuth = $0 }
        )) {
            AuthView()
        }
        .sheet(isPresented: Binding(
            get: { viewModel?.showingPaywall ?? false },
            set: { viewModel?.showingPaywall = $0 }
        )) {
            PaywallView()
        }
        .manageSubscriptionsSheet(isPresented: $isManagingSubscription)
        .sheet(item: Binding(
            get: { viewModel?.exportedFile },
            set: { viewModel?.exportedFile = $0 }
        )) { file in
            ShareSheet(urls: [file.url]).presentationDetents([.medium, .large])
        }
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [.json]) { result in
            viewModel?.importFile(result)
        }
        .alert("Delete Account", isPresented: Binding(
            get: { viewModel?.showDeleteAccountConfirmation ?? false },
            set: { viewModel?.showDeleteAccountConfirmation = $0 }
        )) {
            TextField("Type \(SettingsViewModel.deleteWord) to confirm", text: Binding(
                get: { viewModel?.deleteConfirmationText ?? "" },
                set: { viewModel?.deleteConfirmationText = $0 }
            ))
            .textInputAutocapitalization(.characters)
            .autocorrectionDisabled()
            Button("Delete Permanently", role: .destructive) {
                viewModel?.deleteAccount(requestAppleCode: appleCode)
            }
            .disabled(viewModel?.isDeleteWordTyped != true)
            Button("Cancel", role: .cancel) {
                viewModel?.deleteConfirmationText = ""
            }
        } message: {
            Text("This will permanently delete your account and all associated data. This action cannot be undone. Type \(SettingsViewModel.deleteWord) to confirm.")
        }
        .alert("Delete Without Apple?", isPresented: Binding(
            get: { viewModel?.asksToDeleteWithoutApple ?? false },
            set: { viewModel?.asksToDeleteWithoutApple = $0 }
        )) {
            Button("Delete Permanently", role: .destructive) { viewModel?.deleteAccountWithoutApple() }
            Button("Keep Account", role: .cancel) {}
        } message: {
            Text("Apple didn't confirm, so nothing was deleted yet. You can still delete your account. Last Logged will then stay in your Apple Account's list of apps until you remove it there, under Sign in with Apple.")
        }
        .confirmationDialog("Sign Out?", isPresented: $isConfirmingSignOut, titleVisibility: .visible) {
            Button("Sign Out", role: .destructive) { viewModel?.signOut() }
            Button("Stay Signed In", role: .cancel) {}
        } message: {
            Text("Your trackers stay in your account and are removed from this device. Sign in again to get them back.")
        }
        .confirmationDialog(
            "Sign Out and Lose Changes?",
            isPresented: Binding(
                get: { viewModel?.unsentAtSignOut != nil },
                set: { if !$0 { viewModel?.unsentAtSignOut = nil } }
            ),
            titleVisibility: .visible,
            presenting: viewModel?.unsentAtSignOut
        ) { _ in
            Button("Sign Out and Lose Changes", role: .destructive) {
                viewModel?.signOut(discardingUnsent: true)
            }
            Button("Stay Signed In", role: .cancel) {}
        } message: { _ in
            Text(viewModel?.signOutWarning ?? "")
        }
        .confirmationDialog(
            "Discard Refused Changes?",
            isPresented: Binding(
                get: { viewModel?.asksToDiscardRefused ?? false },
                set: { viewModel?.asksToDiscardRefused = $0 }
            ),
            titleVisibility: .visible
        ) {
            Button("Discard Changes", role: .destructive) { viewModel?.discardRefusedChanges() }
            Button("Keep Them", role: .cancel) {}
        } message: {
            Text("This phone goes back to what your account has saved. The changes the server didn't accept are lost.")
        }
        .alert(
            viewModel?.alertMessage ?? "",
            isPresented: Binding(
                get: { viewModel?.alertMessage != nil },
                set: { if !$0 { viewModel?.dismissAlert() } }
            )
        ) {
            Button("OK") {}
        }
    }

    private struct NoAppleCode: Error {}

    private func appleCode() async throws -> String {
        let request = ASAuthorizationAppleIDProvider().createRequest()
        guard case .appleID(let credential) = try await authorizationController.performRequest(request),
              let code = credential.authorizationCode.flatMap({ String(data: $0, encoding: .utf8) })
        else { throw NoAppleCode() }
        return code
    }

    // MARK: - Settings Form

    private func settingsForm(viewModel: SettingsViewModel) -> some View {
        Form {
            accountSection(viewModel: viewModel)
            subscriptionSection(viewModel: viewModel)
            organizeSection
            remindersSection
            lockSection
            dataSection(viewModel: viewModel)
            privacySection
            aboutSection(viewModel: viewModel)
        }
        .tint(Color.accentColor) // or switches would be green
    }

    // MARK: - Account Section

    private func accountSection(viewModel: SettingsViewModel) -> some View {
        Section("Account") {
            if SupabaseService.shared.accountConflict != nil {
                Button {
                    viewModel.showingAuth = true
                } label: {
                    Label("Finish Signing In", systemImage: "exclamationmark.icloud")
                }
            } else if viewModel.isSignedIn {
                HStack {
                    Image(systemName: "person.crop.circle.fill")
                        .font(.title2)
                        .foregroundStyle(Color.accentColor)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading) {
                        Text("Signed In")
                            .font(.subheadline.bold())
                        if let email = viewModel.userEmail {
                            Text(email)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                syncStatusRow(viewModel: viewModel)

                Button(role: .destructive) {
                    isConfirmingSignOut = true
                } label: {
                    HStack {
                        Text("Sign Out")
                        if viewModel.isSigningOut {
                            Spacer()
                            ProgressView()
                        }
                    }
                }
                .disabled(viewModel.isSigningOut)

                Button(role: .destructive) {
                    viewModel.showDeleteAccountConfirmation = true
                } label: {
                    HStack {
                        Label("Delete Account", systemImage: "trash.circle")
                        if viewModel.isDeletingAccount {
                            Spacer()
                            ProgressView()
                        }
                    }
                }
                .disabled(viewModel.isDeletingAccount)
            } else {
                Button {
                    viewModel.showingAuth = true
                } label: {
                    Label(
                        viewModel.isSessionExpired ? "Sign In Again" : "Sign In to Sync",
                        systemImage: "person.crop.circle"
                    )
                }
            }
        }
    }

    @ViewBuilder
    private func syncStatusRow(viewModel: SettingsViewModel) -> some View {
        HStack {
            Label(viewModel.syncStatusText, systemImage: viewModel.syncStatusIcon)
                .foregroundStyle(.secondary)
            Spacer()
            Button("Sync Now") {
                SupabaseService.shared.syncNow()
            }
            .buttonStyle(.borderless)
            .disabled(SupabaseService.shared.isSyncing || !SupabaseService.shared.isNetworkAvailable)
        }
        .font(.subheadline)

        if viewModel.refusedCount > 0 {
            HStack {
                Button("Try Again") { viewModel.retryRefusedChanges() }
                Spacer()
                Button("Discard", role: .destructive) { viewModel.asksToDiscardRefused = true }
            }
            .buttonStyle(.borderless)
            .font(.subheadline)
            .disabled(SupabaseService.shared.isSyncing)
        }
    }

    // MARK: - Subscription Section

    /// Outside the account section: Premium can be bought without an account.
    private func subscriptionSection(viewModel: SettingsViewModel) -> some View {
        Section {
            LabeledContent("Plan", value: viewModel.subscriptionTierLabel)

            switch RevenueCatService.shared.subscriptionTier {
            case .free:
                Button("See Premium") { viewModel.showingPaywall = true }
            case .premium:
                if RevenueCatService.shared.subscriptionStore == .appStore {
                    Button("Manage Subscription") { isManagingSubscription = true }
                }
            case .lifetime:
                // Paid once. There is nothing to manage or cancel.
                EmptyView()
            }

            Button {
                viewModel.restorePurchases()
            } label: {
                HStack {
                    Text("Restore Purchases")
                    if viewModel.isRestoringPurchases {
                        Spacer()
                        ProgressView()
                    }
                }
            }
            .disabled(viewModel.isRestoringPurchases)
        } header: {
            Text("Subscription")
        } footer: {
            if RevenueCatService.shared.subscriptionTier == .premium,
               RevenueCatService.shared.subscriptionStore == .googlePlay {
                Text("You subscribed on another device. Change or cancel it from there.")
            }
        }
    }

    // MARK: - Reminders Section

    private var remindersSection: some View {
        Section {
            Toggle("Reminders", isOn: $reminders.isEnabled)

            if reminders.isEnabled {
                DatePicker("Reminder Time", selection: reminderTime, displayedComponents: .hourAndMinute)

                switch reminders.access {
                case .denied:
                    VStack(alignment: .leading, spacing: 4) {
                        Label("Notifications are blocked", systemImage: "bell.slash")
                        Text("Reminders can't reach you until you allow notifications in the Settings app.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
                    }
                case .notAsked:
                    Button("Allow Notifications") { Task { await reminders.requestAccess() } }
                case .allowed, .unknown:
                    if reminders.waitingCount > 0 {
                        Text("iOS holds \(ReminderPlan.systemLimit) reminders at a time. Trackers still waiting for a place: \(reminders.waitingCount). They're the ones due last.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        } header: {
            Text("Reminders")
        } footer: {
            if reminders.isEnabled {
                Text("You'll hear about a tracker on the day it's due, daily for a week after that, then weekly until you log it. Turn off a single tracker on its own page.")
            }
        }
    }

    private var reminderTime: Binding<Date> {
        Binding(
            get: {
                Calendar.current.date(
                    bySettingHour: reminders.time.hour, minute: reminders.time.minute, second: 0, of: Date()
                ) ?? Date()
            },
            set: { date in
                let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
                reminders.time = ReminderTime(hour: parts.hour ?? 9, minute: parts.minute ?? 0)
            }
        )
    }

    // MARK: - Lock Section

    private var lockSection: some View {
        Section {
            if lock.method == .none, !lock.isEnabled {
                Text("This device has no passcode, so the app can't be locked. Set one in the Settings app first.")
                    .foregroundStyle(.secondary)
            } else {
                Toggle("Require \(lock.method.name)", isOn: Binding(
                    get: { lock.isEnabled },
                    set: { isEnabled in Task { await lock.setEnabled(isEnabled) } }
                ))
            }
        } header: {
            Text("App Lock")
        } footer: {
            if lock.isEnabled {
                Text("Last Logged locks when you leave it, and hides its contents in the app switcher.")
            }
        }
    }

    // MARK: - Privacy Section

    private var privacySection: some View {
        Section {
            Toggle("Share Usage Statistics", isOn: $analytics.isEnabled)
        } header: {
            Text("Privacy")
        } footer: {
            Text("Anonymous counts of things like how often a log is made. They never include your trackers, notes or email address.")
        }
    }

    // MARK: - Data Section

    private var organizeSection: some View {
        Section("Trackers") {
            NavigationLink { CategoriesView() } label: { Label("Categories", systemImage: "tag") }
            NavigationLink { ArchiveView() } label: { Label("Archived Trackers", systemImage: "archivebox") }
        }
    }

    private func dataSection(viewModel: SettingsViewModel) -> some View {
        Section {
            Button("Export Data", systemImage: "square.and.arrow.up") { isChoosingExport = true }
                .disabled(viewModel.isExporting)
                .confirmationDialog("Export Data", isPresented: $isChoosingExport) {
                    Button("Everything (JSON)") { viewModel.exportDataLocally(as: .json) }
                    Button("History for Spreadsheets (CSV)") { viewModel.exportDataLocally(as: .csv) }
                }

            Button("Import Data", systemImage: "square.and.arrow.down") { isImporting = true }

            Button(role: .destructive) {
                viewModel.showClearDataConfirmation = true
            } label: {
                HStack {
                    Label("Clear All Data", systemImage: "trash")
                    if viewModel.isClearingData {
                        Spacer()
                        ProgressView()
                    }
                }
            }
            .tint(UrgencyLevel.overdue.color)
            .foregroundStyle(UrgencyLevel.overdue.color)
            .disabled(viewModel.isClearingData)
            .accessibilityHint("Permanently deletes all trackers, history and your own categories")
            .confirmationDialog(
                "Clear All Data?",
                isPresented: Binding(
                    get: { viewModel.showClearDataConfirmation },
                    set: { viewModel.showClearDataConfirmation = $0 }
                ),
                titleVisibility: .visible
            ) {
                Button("Delete Everything", role: .destructive) {
                    viewModel.clearAllData()
                }
            } message: {
                Text("This permanently deletes all your trackers, their history and the categories you made. If you're signed in, it deletes them from your account and your other devices too.")
            }
        } header: {
            Text("Data")
        } footer: {
            Text("The JSON file holds everything and can be imported again, here or on another device. Importing adds what's missing and never deletes.")
        }
    }

    // MARK: - About Section

    private func aboutSection(viewModel: SettingsViewModel) -> some View {
        Section("About") {
            HStack {
                Text("Version")
                Spacer()
                Text("\(viewModel.appVersion) (\(viewModel.buildNumber))")
                    .foregroundStyle(.secondary)
            }

            Link(destination: AppLinks.privacy) {
                Label("Privacy Policy", systemImage: "hand.raised")
            }

            Link(destination: AppLinks.terms) {
                Label("Terms of Service", systemImage: "doc.text")
            }

            Link(destination: AppLinks.support) {
                Label("Contact Support", systemImage: "questionmark.circle")
            }

            NavigationLink { AcknowledgementsView() } label: {
                Label("Open Source Licenses", systemImage: "chevron.left.forwardslash.chevron.right")
            }
        }
    }
}

#Preview {
    SettingsView()
        .modelContainer(for: [TrackerItem.self, CompletionLog.self, TrackerCategory.self], inMemory: true)
}
