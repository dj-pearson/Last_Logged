import Foundation
import SwiftData

@MainActor
@Observable
final class SettingsViewModel {
    private let modelContext: ModelContext
    private let account: SupabaseService

    // MARK: - Account State (reads from singletons)

    var isSignedIn: Bool {
        account.isSignedIn
    }

    var userEmail: String? {
        account.currentUserEmail
    }

    var isSessionExpired: Bool {
        account.session.isExpired
    }

    var syncStatusText: String { account.statusText }
    var syncStatusIcon: String { account.statusIcon }
    /// Changes the server turned down, which the user can send again or discard.
    var refusedCount: Int { account.refusedCount }

    var subscriptionTierLabel: String {
        switch RevenueCatService.shared.subscriptionTier {
        case .free: return String(localized: "Free")
        case .premium: return String(localized: "Premium")
        case .lifetime: return String(localized: "Premium, for life")
        }
    }

    var isPremium: Bool {
        RevenueCatService.shared.isPremium
    }

    // MARK: - Data

    var showClearDataConfirmation = false
    var showDeleteAccountConfirmation = false
    var deleteConfirmationText = ""

    /// Typed to confirm deleting the account, in the user's language.
    static let deleteWord = String(localized: "DELETE", comment: "Typed to confirm deleting the account. Keep it short and in capitals.")

    var isDeleteWordTyped: Bool {
        deleteConfirmationText.trimmingCharacters(in: .whitespaces).localizedUppercase == Self.deleteWord.localizedUppercase
    }
    var isExporting = false
    var exportedFile: ExportedFile?
    var isClearingData = false
    var isDeletingAccount = false
    /// Set when Apple's sheet gave no code, while asking whether to delete anyway.
    var asksToDeleteWithoutApple = false
    var isSigningOut = false
    /// What signing out would lose.
    struct UnsentChanges: Equatable {
        /// Not sent yet, for want of a connection or time.
        let waiting: Int
        /// Sent and turned down by the server.
        let refused: Int
    }
    /// Set while asking whether to sign out and lose these changes.
    var unsentAtSignOut: UnsentChanges?
    /// Set while asking whether to discard the changes the server refused.
    var asksToDiscardRefused = false
    /// Confirms something that already happened.
    var noticeMessage: String?
    var lastError: String?

    /// Shown as an alert. The form is long, and what failed may be far from its top.
    var alertMessage: String? { lastError ?? noticeMessage }

    func dismissAlert() {
        lastError = nil
        noticeMessage = nil
    }

    // MARK: - Navigation

    var showingPaywall = false
    var showingAuth = false
    var isRestoringPurchases = false

    // MARK: - App Info

    var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
    }

    var buildNumber: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
    }

    // MARK: - Init

    init(modelContext: ModelContext, account: SupabaseService = .shared) {
        self.modelContext = modelContext
        self.account = account
    }

    // MARK: - Actions

    /// Asks first when unsent changes would be lost.
    @discardableResult
    func signOut(discardingUnsent: Bool = false) -> Task<Void, Never> {
        isSigningOut = true
        return Task {
            switch await account.signOut(discardingUnsent: discardingUnsent) {
            case .done: noticeMessage = String(localized: "account.notice.signedOut")
            case .unsentChanges(let waiting, let refused):
                unsentAtSignOut = UnsentChanges(waiting: waiting, refused: refused)
            }
            isSigningOut = false
        }
    }

    /// Explains what signing out now would lose, and why.
    var signOutWarning: String {
        guard let unsent = unsentAtSignOut else { return "" }
        switch (unsent.waiting, unsent.refused) {
        case (let waiting, 0):
            return String(localized: "\(waiting) changes haven't been backed up yet. Signing out removes your trackers from this device, so those changes would be lost.")
        case (0, let refused):
            return String(localized: "account.signOut.refused \(refused)")
        case (let waiting, let refused):
            return String(localized: "account.signOut.mixed \(waiting) \(refused)")
        }
    }

    @discardableResult
    func retryRefusedChanges() -> Task<Void, Never> {
        Task { await account.retryRefusedChanges() }
    }

    @discardableResult
    func discardRefusedChanges() -> Task<Void, Never> {
        Task { await account.discardRefusedChanges() }
    }

    /// Shows Apple's sheet and returns its authorization code.
    typealias AppleCodeRequest = @MainActor () async throws -> String

    /// Apple wants its token revoked along with the account, and only the user can get
    /// the code for that. Not getting one is no reason to keep the account, so then the
    /// user decides.
    @discardableResult
    func deleteAccount(requestAppleCode: @escaping AppleCodeRequest) -> Task<Void, Never>? {
        guard isDeleteWordTyped else {
            lastError = String(localized: "account.error.typeDelete \(Self.deleteWord)")
            return nil
        }
        deleteConfirmationText = ""
        return delete { [account] in
            guard try await account.deletionNeedsAppleCode() else { return .delete(appleCode: nil) }
            do {
                return .delete(appleCode: try await requestAppleCode())
            } catch {
                return .ask
            }
        }
    }

    @discardableResult
    func deleteAccountWithoutApple() -> Task<Void, Never>? {
        delete { .delete(appleCode: nil) }
    }

    private enum DeletionStep {
        case delete(appleCode: String?)
        case ask
    }

    private func delete(_ prepare: @escaping @MainActor () async throws -> DeletionStep) -> Task<Void, Never>? {
        guard !isDeletingAccount else { return nil }
        isDeletingAccount = true
        lastError = nil
        return Task {
            do {
                switch try await prepare() {
                case .delete(let code):
                    try await account.deleteAccount(appleCode: code)
                    noticeMessage = String(localized: "account.notice.deleted")
                case .ask:
                    asksToDeleteWithoutApple = true
                }
            } catch {
                lastError = (error as? AccountError ?? .server).localizedDescription
                AnalyticsService.shared.trackError("delete_account_failed", error: error)
            }
            isDeletingAccount = false
        }
    }

    func restorePurchases() {
        isRestoringPurchases = true
        lastError = nil
        Task {
            do {
                try await RevenueCatService.shared.restorePurchases()
                noticeMessage = RevenueCatService.shared.isPremium
                    ? String(localized: "Your Premium purchase is restored.")
                    : String(localized: "We found no Premium purchase for this Apple Account.")
            } catch {
                lastError = PurchaseFailure(error).localizedDescription
            }
            isRestoringPurchases = false
        }
    }

    /// Clears the account's copy too: the deletions sync like any other edit. Only rows
    /// that are here can be deleted, so an account that has never synced to this phone is
    /// read first. Without that it would all come back.
    @discardableResult
    func clearAllData() -> Task<Void, Never>? {
        guard !isClearingData else { return nil }
        guard account.awaitsFirstSync else {
            deleteEverything()
            return nil
        }
        isClearingData = true
        return Task {
            await account.sync()
            if account.awaitsFirstSync {
                lastError = String(localized: "Your account hasn't synced to this device yet, so nothing was cleared. Check your connection and try again.")
            } else {
                deleteEverything()
            }
            isClearingData = false
        }
    }

    private func deleteEverything() {
        do {
            try TrackerStore.deleteEverything(in: modelContext)
            try modelContext.save()
            lastError = nil
        } catch {
            modelContext.rollback()
            lastError = String(localized: "error.clearFailed")
            AnalyticsService.shared.trackError("clear_data_failed", error: error)
        }
        account.localDataChanged()
    }

    // MARK: - Export and import

    /// A file ready to be shared.
    struct ExportedFile: Identifiable {
        let url: URL
        var id: URL { url }
    }

    /// Reads the database only when asked to, not each time the screen is drawn.
    func exportDataLocally(as format: Backup.Format) {
        isExporting = true
        defer { isExporting = false }
        do {
            exportedFile = ExportedFile(url: try Backup.write(try Backup.document(in: modelContext), as: format))
            lastError = nil
        } catch {
            lastError = String(localized: "The export couldn't be made. Check that your device has free space.")
            AnalyticsService.shared.trackError("export", error: error)
        }
    }

    func importFile(_ result: Result<URL, any Error>) {
        do {
            let url = try result.get()
            // Files outside the app's own folders are lent, not given.
            let isLent = url.startAccessingSecurityScopedResource()
            defer { if isLent { url.stopAccessingSecurityScopedResource() } }
            try importData(try Data(contentsOf: url))
        } catch {
            lastError = (error as? ExportDocument.ReadingProblem)?.localizedDescription
                ?? String(localized: "The file couldn't be imported. Nothing was changed.")
            if !(error is ExportDocument.ReadingProblem) {
                AnalyticsService.shared.trackError("import", error: error)
            }
        }
    }

    func importData(_ data: Data) throws {
        let document = try ExportDocument.read(data)
        let isPremium = isPremium
        let report = try LocalWriter(context: modelContext).write("import") {
            try Backup.merge(document, isPremium: isPremium, into: $0)
        }
        lastError = nil
        noticeMessage = Self.text(for: report)
    }

    static func text(for report: Backup.Report) -> String {
        guard report.trackers + report.logs > 0 else {
            return String(localized: "Everything in this file was here already.")
        }
        var text = String(localized: "Trackers added: \(report.trackers). History entries added: \(report.logs).")
        if report.archivedForRoom > 0 {
            text += " " + String(localized: "The free plan had no room for \(report.archivedForRoom) trackers, so they're in the archive.")
        }
        return text
    }
}
