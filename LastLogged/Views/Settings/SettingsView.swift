import SwiftUI
import SwiftData
import UIKit

struct SettingsView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @State private var viewModel: SettingsViewModel?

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
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .onAppear {
            if viewModel == nil {
                viewModel = SettingsViewModel(modelContext: modelContext)
            }
        }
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
        .sheet(isPresented: Binding(
            get: { viewModel?.showingCancellation ?? false },
            set: { viewModel?.showingCancellation = $0 }
        )) {
            CancellationView {
                // User confirmed cancellation — open Apple subscription management
                if let url = URL(string: "https://apps.apple.com/account/subscriptions") {
                    UIApplication.shared.open(url)
                }
            }
        }
        .alert("Delete Account", isPresented: Binding(
            get: { viewModel?.showDeleteAccountConfirmation ?? false },
            set: { viewModel?.showDeleteAccountConfirmation = $0 }
        )) {
            TextField("Type DELETE to confirm", text: Binding(
                get: { viewModel?.deleteConfirmationText ?? "" },
                set: { viewModel?.deleteConfirmationText = $0 }
            ))
            .autocapitalization(.allCharacters)
            Button("Delete Permanently", role: .destructive) {
                viewModel?.deleteAccount()
            }
            .disabled(viewModel?.deleteConfirmationText != "DELETE")
            Button("Cancel", role: .cancel) {
                viewModel?.deleteConfirmationText = ""
            }
        } message: {
            Text("This will permanently delete your account and all associated data. This action cannot be undone. Type DELETE to confirm.")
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
        } message: { count in
            Text("\(count) changes haven't been backed up yet. Signing out removes your trackers from this device, so those changes would be lost.")
        }
        .alert(
            viewModel?.noticeMessage ?? "",
            isPresented: Binding(
                get: { viewModel?.noticeMessage != nil },
                set: { if !$0 { viewModel?.noticeMessage = nil } }
            )
        ) {
            Button("OK") {}
        }
    }

    // MARK: - Settings Form

    private func settingsForm(viewModel: SettingsViewModel) -> some View {
        Form {
            if let error = viewModel.lastError {
                Section {
                    HStack {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                        Text(error)
                            .font(.subheadline)
                            .foregroundStyle(.red)
                        Spacer()
                        Button {
                            viewModel.lastError = nil
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            accountSection(viewModel: viewModel)
            securitySection()
            notificationsSection(viewModel: viewModel)
            dataSection(viewModel: viewModel)
            aboutSection(viewModel: viewModel)
        }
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

                HStack {
                    Text("Subscription")
                    Spacer()
                    Text(viewModel.subscriptionTierLabel)
                        .foregroundStyle(.secondary)
                }

                if !viewModel.isPremium {
                    Button {
                        viewModel.showingPaywall = true
                    } label: {
                        Label("Upgrade to Premium", systemImage: "star.fill")
                    }
                } else {
                    Button {
                        viewModel.showingCancellation = true
                    } label: {
                        Label("Manage Subscription", systemImage: "creditcard")
                    }
                }

                Button(role: .destructive) {
                    viewModel.signOut()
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

                HStack {
                    Text("Subscription")
                    Spacer()
                    Text(viewModel.subscriptionTierLabel)
                        .foregroundStyle(.secondary)
                }

                if !viewModel.isPremium {
                    Button {
                        viewModel.showingPaywall = true
                    } label: {
                        Label("Upgrade to Premium", systemImage: "star.fill")
                    }
                }
            }
        }
    }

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
    }

    // MARK: - Security Section

    @State private var biometricService = BiometricService.shared

    private func securitySection() -> some View {
        Section("Security") {
            if biometricService.availableBiometricType != .none {
                Toggle(
                    "Require \(biometricService.biometricName)",
                    isOn: Binding(
                        get: { biometricService.isEnabled },
                        set: { _ in
                            Task {
                                _ = await biometricService.toggleEnabled()
                            }
                        }
                    )
                )
                .accessibilityLabel("Require \(biometricService.biometricName) to unlock")
                .accessibilityHint("When enabled, the app requires authentication to open")
            } else {
                HStack {
                    Image(systemName: "lock.slash")
                        .foregroundStyle(.secondary)
                    Text("Biometric authentication not available on this device")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: - Notifications Section

    private func notificationsSection(viewModel: SettingsViewModel) -> some View {
        Section("Notifications") {
            Toggle("Reminders", isOn: Binding(
                get: { viewModel.remindersEnabled },
                set: { viewModel.remindersEnabled = $0 }
            ))

            if viewModel.remindersEnabled {
                DatePicker(
                    "Default Reminder Time",
                    selection: Binding(
                        get: { viewModel.defaultReminderTime },
                        set: { newValue in
                            viewModel.defaultReminderTime = newValue
                            // Reschedule notifications with the new preferred time
                            Task { @MainActor in
                                await NotificationService.shared.rescheduleAllNotifications(modelContext: modelContext)
                            }
                        }
                    ),
                    displayedComponents: .hourAndMinute
                )

                if NotificationService.shared.skippedItemCount > 0 {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(NotificationService.shared.skippedItemCount) tracker\(NotificationService.shared.skippedItemCount == 1 ? "" : "s") without reminders")
                                .font(.subheadline)
                                .foregroundStyle(.orange)
                            if !viewModel.isPremium {
                                Text("Upgrade to Premium for unlimited server-side reminders")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(NotificationService.shared.skippedItemCount) trackers without reminders due to iOS notification limit")
                }
            }
        }
    }

    // MARK: - Data Section

    private func dataSection(viewModel: SettingsViewModel) -> some View {
        Section("Data") {
            ShareLink(
                item: viewModel.exportDataLocally(),
                subject: Text("Last Logged Export"),
                message: Text("My Last Logged data export")
            ) {
                Label("Export Data", systemImage: "square.and.arrow.up")
            }
            .accessibilityHint("Share your tracker data as a file")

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
            .disabled(viewModel.isClearingData)
            .accessibilityHint("Permanently deletes all trackers and history")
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
                Text("This permanently deletes all your trackers and history. If you are signed in, it deletes them from your account and your other devices too.")
            }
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

            Link(destination: URL(string: "https://lastlogged.com/privacy")!) {
                Label("Privacy Policy", systemImage: "hand.raised")
            }

            Link(destination: URL(string: "https://lastlogged.com/terms")!) {
                Label("Terms of Service", systemImage: "doc.text")
            }

            Link(destination: URL(string: "mailto:support@lastlogged.com")!) {
                Label("Contact Support", systemImage: "envelope")
            }
        }
    }
}

#Preview {
    SettingsView()
        .modelContainer(for: [TrackerItem.self, CompletionLog.self, TrackerCategory.self], inMemory: true)
}
