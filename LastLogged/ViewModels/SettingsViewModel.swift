import Foundation
import SwiftData

@MainActor
@Observable
final class SettingsViewModel {
    private let modelContext: ModelContext

    // MARK: - Account State (reads from singletons)

    var isSignedIn: Bool {
        SupabaseService.shared.isSignedIn
    }

    var userEmail: String? {
        SupabaseService.shared.currentUserEmail
    }

    var isSessionExpired: Bool {
        SupabaseService.shared.session.isExpired
    }

    /// One line about the state of cloud backup.
    var syncStatusText: String {
        let service = SupabaseService.shared
        if service.isSyncing { return String(localized: "sync.status.syncing") }
        if !service.isNetworkAvailable || service.lastFailure == .offline {
            return service.unsentCount == 0
                ? String(localized: "sync.status.offline")
                : String(localized: "sync.status.offlinePending \(service.unsentCount)")
        }
        if service.lastFailure != nil { return String(localized: "sync.status.failed") }
        if service.unsentCount > 0 { return String(localized: "sync.status.pending \(service.unsentCount)") }
        guard let date = service.lastSyncedAt else { return String(localized: "sync.status.never") }
        return String(localized: "sync.status.upToDate \(date.formatted(.relative(presentation: .named)))")
    }

    var syncStatusIcon: String {
        let service = SupabaseService.shared
        if service.isSyncing { return "arrow.triangle.2.circlepath" }
        if !service.isNetworkAvailable || service.lastFailure == .offline { return "wifi.slash" }
        if service.lastFailure != nil { return "exclamationmark.icloud" }
        return service.unsentCount > 0 ? "icloud.and.arrow.up" : "checkmark.icloud"
    }

    var subscriptionTierLabel: String {
        switch RevenueCatService.shared.subscriptionTier {
        case .free: return "Free"
        case .premium: return "Premium"
        case .lifetime: return "Lifetime"
        }
    }

    var isPremium: Bool {
        RevenueCatService.shared.isPremium
    }

    // MARK: - Notifications

    @ObservationIgnored
    var remindersEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: "remindersEnabled") }
        set { UserDefaults.standard.set(newValue, forKey: "remindersEnabled") }
    }

    @ObservationIgnored
    var defaultReminderHour: Int {
        get {
            let val = UserDefaults.standard.integer(forKey: "defaultReminderHour")
            return val == 0 ? 9 : val // default to 9 AM
        }
        set { UserDefaults.standard.set(newValue, forKey: "defaultReminderHour") }
    }

    @ObservationIgnored
    var defaultReminderMinute: Int {
        get { UserDefaults.standard.integer(forKey: "defaultReminderMinute") }
        set { UserDefaults.standard.set(newValue, forKey: "defaultReminderMinute") }
    }

    var defaultReminderTime: Date {
        get {
            var components = DateComponents()
            components.hour = defaultReminderHour
            components.minute = defaultReminderMinute
            return Calendar.current.date(from: components) ?? Date()
        }
        set {
            let components = Calendar.current.dateComponents([.hour, .minute], from: newValue)
            defaultReminderHour = components.hour ?? 9
            defaultReminderMinute = components.minute ?? 0
        }
    }

    // MARK: - Data

    var showClearDataConfirmation = false
    var showDeleteAccountConfirmation = false
    var deleteConfirmationText = ""
    var isExporting = false
    var isClearingData = false
    var isDeletingAccount = false
    var isSigningOut = false
    /// Set while asking whether to sign out and lose this many changes.
    var unsentAtSignOut: Int?
    /// Confirms something that already happened.
    var noticeMessage: String?
    var lastError: String?

    // MARK: - Navigation

    var showingPaywall = false
    var showingAuth = false
    var showingCancellation = false

    // MARK: - App Info

    var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
    }

    var buildNumber: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
    }

    // MARK: - Init

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
        // Default reminders to enabled if not yet set
        if !UserDefaults.standard.bool(forKey: "remindersEnabledInitialized") {
            UserDefaults.standard.set(true, forKey: "remindersEnabled")
            UserDefaults.standard.set(true, forKey: "remindersEnabledInitialized")
        }
    }

    // MARK: - Actions

    /// Asks first when unsent changes would be lost.
    func signOut(discardingUnsent: Bool = false) {
        isSigningOut = true
        Task {
            switch await SupabaseService.shared.signOut(discardingUnsent: discardingUnsent) {
            case .done: noticeMessage = String(localized: "account.notice.signedOut")
            case .unsentChanges(let count): unsentAtSignOut = count
            }
            isSigningOut = false
        }
    }

    func deleteAccount() {
        guard deleteConfirmationText == "DELETE" else {
            lastError = String(localized: "account.error.typeDelete")
            return
        }
        isDeletingAccount = true
        lastError = nil
        Task {
            do {
                try await SupabaseService.shared.deleteAccount()
                noticeMessage = String(localized: "account.notice.deleted")
            } catch {
                lastError = (error as? AccountError ?? .server).localizedDescription
                AnalyticsService.shared.trackError("delete_account_failed", error: error)
            }
            deleteConfirmationText = ""
            isDeletingAccount = false
        }
    }

    /// Clears the account's copy too: the deletions sync like any other edit.
    func clearAllData() {
        isClearingData = true
        do {
            try TrackerStore.deleteEverything(in: modelContext)
            try modelContext.save()
            lastError = nil
        } catch {
            lastError = String(localized: "error.clearFailed")
            AnalyticsService.shared.trackError("clear_data_failed", error: error)
        }
        NotificationCenter.default.post(name: .localDataDidChange, object: nil)
        SupabaseService.shared.scheduleSync()
        let context = modelContext
        Task { await NotificationService.shared.rescheduleAllNotifications(modelContext: context) }
        isClearingData = false
    }

    func exportDataLocally() -> String {
        var result: [String: Any] = [:]

        let categoryDescriptor = TrackerStore.liveCategories()
        let itemDescriptor = TrackerStore.liveTrackers()
        let logDescriptor = TrackerStore.liveLogs()

        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]

        if let categories = try? modelContext.fetch(categoryDescriptor) {
            result["categories"] = categories.map { cat in
                [
                    "id": cat.id.uuidString,
                    "name": cat.name,
                    "iconName": cat.iconName,
                    "colorHex": cat.colorHex,
                    "sortOrder": cat.sortOrder,
                    "isDefault": cat.isDefault,
                ] as [String: Any]
            }
        }

        if let items = try? modelContext.fetch(itemDescriptor) {
            result["trackerItems"] = items.map { item in
                var dict: [String: Any] = [
                    "id": item.id.uuidString,
                    "name": item.name,
                    "categoryId": item.categoryId.uuidString,
                    "iconName": item.iconName,
                    "sortOrder": item.sortOrder,
                    "isArchived": item.isArchived,
                    "createdAt": formatter.string(from: item.createdAt),
                ]
                if let interval = item.reminderIntervalDays {
                    dict["reminderIntervalDays"] = interval
                }
                if let last = item.lastCompletedAt {
                    dict["lastCompletedAt"] = formatter.string(from: last)
                }
                return dict
            }
        }

        if let logs = try? modelContext.fetch(logDescriptor) {
            result["completionLogs"] = logs.map { log in
                var dict: [String: Any] = [
                    "id": log.id.uuidString,
                    "trackerItemId": log.trackerItemId.uuidString,
                    "completedAt": formatter.string(from: log.completedAt),
                ]
                if let notes = log.notes {
                    dict["notes"] = notes
                }
                return dict
            }
        }

        if let data = try? JSONSerialization.data(withJSONObject: result, options: .prettyPrinted),
           let jsonString = String(data: data, encoding: .utf8) {
            return jsonString
        }
        return "{}"
    }
}
