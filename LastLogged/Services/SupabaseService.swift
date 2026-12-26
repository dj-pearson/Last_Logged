import Foundation
import Network
import Observation
import SwiftData

/// The account on this device: who is signed in, whose data is stored, and when
/// it is synced. `SyncEngine` does a pass; this decides whether one may run.
@MainActor
@Observable
final class SupabaseService {
    static let shared = SupabaseService(
        gateway: SupabaseGateway(
            // The SDK traps on a URL without a valid host, which the placeholder is.
            // AppSecrets.validate() reports it; requests to the stand-in just fail.
            url: AppSecrets.serviceURL(AppSecrets.supabaseURL) ?? URL(string: "https://supabase.invalid")!,
            key: AppSecrets.supabaseAnonKey
        ),
        edge: .configured(),
        purchases: .shared,
        device: SystemDeviceTraces(),
        reminders: .shared
    )

    /// Someone signed in while this device still held another account's unsent
    /// changes. Nothing syncs until the user decides.
    struct AccountConflict: Equatable {
        let newUser: AuthUser
        let unsentCount: Int
    }

    enum SignOutResult: Equatable {
        case done
        /// Signing out now would lose these. Nothing has changed yet. `refused` are
        /// the ones the server turned down, which no amount of waiting will send.
        case unsentChanges(waiting: Int, refused: Int)
    }

    // MARK: - State

    private(set) var session = SessionState.unknown
    private(set) var isSyncing = false
    private(set) var lastSyncedAt: Date?
    /// Every change the server hasn't accepted, refused ones included.
    private(set) var unsentCount = 0
    /// Changes the server turned down. They wait for the user to try again or
    /// discard them.
    private(set) var refusedCount = 0
    private(set) var isNetworkAvailable = true
    /// Why the last pass stopped, or nil if it finished.
    private(set) var lastFailure: SyncFailure?
    private(set) var accountConflict: AccountConflict?
    private var isExpiryDismissed = false

    var isSignedIn: Bool { session.user != nil }
    var currentUserEmail: String? { session.user?.email }
    var showsExpiryNotice: Bool { session.isExpired && !isExpiryDismissed }

    @ObservationIgnored private let gateway: any AccountGateway
    @ObservationIgnored private let edge: EdgeFunctions
    @ObservationIgnored private let purchases: RevenueCatService
    @ObservationIgnored private let device: any DeviceTraces
    @ObservationIgnored private let reminders: ReminderPreferences
    @ObservationIgnored private let retry: RetryPolicy

    @ObservationIgnored private var container: ModelContainer?
    @ObservationIgnored private var profileIds: [UUID: UUID] = [:]
    @ObservationIgnored private var settledUser: UUID?
    @ObservationIgnored private var isEndingSession = false
    @ObservationIgnored private var needsAnotherPass = false
    @ObservationIgnored private var syncTask: Task<Void, Never>?
    @ObservationIgnored private var debounceTask: Task<Void, Never>?
    @ObservationIgnored private var eventTask: Task<Void, Never>?
    @ObservationIgnored private let networkMonitor = NWPathMonitor()

    init(
        gateway: any AccountGateway,
        edge: EdgeFunctions,
        purchases: RevenueCatService,
        device: any DeviceTraces,
        reminders: ReminderPreferences,
        retry: RetryPolicy = RetryPolicy()
    ) {
        self.gateway = gateway
        self.edge = edge
        self.purchases = purchases
        self.device = device
        self.reminders = reminders
        self.retry = retry
    }

    /// The store every screen, sync and notification action works in.
    var mainContext: ModelContext? { container?.mainContext }

    /// Call once at launch, before the first screen.
    func start(container: ModelContainer, monitorsNetwork: Bool = true) {
        self.container = container
        refreshCounts()
        lastSyncedAt = mainContext.flatMap { try? SyncState.existing(in: $0) }?.lastSyncedAt

        let events = gateway.events
        eventTask = Task { [weak self] in
            for await event in events { await self?.handle(event) }
        }
        if monitorsNetwork { startNetworkMonitoring() }
    }

    // MARK: - Session

    /// The one path by which `session` changes.
    func handle(_ event: AuthEvent) async {
        let owner = mainContext.flatMap { try? SyncState.existing(in: $0) }?.ownerAuthId
        let previous = session
        session = previous.reduce(event, isRequested: isEndingSession, localOwner: owner)

        if session.isExpired, !previous.isExpired {
            isExpiryDismissed = false
            settledUser = nil
            if case .signedIn = previous { AnalyticsService.shared.trackEvent("session_expired") }
        }
        if let user = session.user {
            await settle(user)
        } else {
            settledUser = nil
            if session == .signedOut, !isEndingSession { await purchases.identify(nil) }
        }
    }

    func dismissExpiryNotice() {
        isExpiryDismissed = true
    }

    /// Makes the stored data belong to `user`, then connects everything that is
    /// per account. Runs once per sign-in, however many events announce it.
    private func settle(_ user: AuthUser) async {
        guard settledUser != user.id, let context = mainContext else { return }
        settledUser = user.id
        do {
            let state = try SyncState.current(in: context)
            if let owner = state.ownerAuthId, owner != user.id {
                let unsent = try TrackerStore.unsentCount(in: context)
                guard unsent == 0 else {
                    accountConflict = AccountConflict(newUser: user, unsentCount: unsent)
                    return
                }
                try removeLocalData(in: context)
            }
            try adopt(user, in: context)
        } catch {
            settledUser = nil
            AnalyticsService.shared.trackError("account_adopt", error: error)
            return
        }
        await connect(user)
    }

    private func adopt(_ user: AuthUser, in context: ModelContext) throws {
        try SyncState.current(in: context).ownerAuthId = user.id
        try context.save()
        lastSyncedAt = try SyncState.current(in: context).lastSyncedAt
        accountConflict = nil
        refreshCounts()
    }

    private func connect(_ user: AuthUser) async {
        syncNow()
        await purchases.identify(user.id)
        await device.requestPushToken()
        await registerStoredPushToken()
    }

    /// Drops the previous account's data, unsent changes included.
    func resolveConflictByReplacing() async {
        guard let conflict = accountConflict, let context = mainContext else { return }
        do {
            try removeLocalData(in: context)
            try adopt(conflict.newUser, in: context)
        } catch {
            AnalyticsService.shared.trackError("account_replace", error: error)
            return
        }
        await connect(conflict.newUser)
    }

    /// Signs the new account out again and keeps the previous account's data, so
    /// its owner can sign in and sync.
    func resolveConflictByKeeping() async {
        guard accountConflict != nil else { return }
        accountConflict = nil
        settledUser = nil
        isEndingSession = true
        await gateway.signOut()
        isEndingSession = false
        let owner = mainContext.flatMap { try? SyncState.existing(in: $0) }?.ownerAuthId
        session = SessionState.signedOut.reduce(.initial(nil), localOwner: owner)
        isExpiryDismissed = false
    }

    // MARK: - Sign-in

    func signInWithApple(idToken: String, nonce: String, fullName: String?) async throws {
        await handle(.signedIn(try await gateway.signInWithApple(
            idToken: idToken, nonce: nonce, fullName: fullName
        )))
    }

    func signInEmail(email: String, password: String) async throws {
        await handle(.signedIn(try await gateway.signIn(email: email, password: password)))
    }

    /// Leaves the user signed out when the address has to be confirmed first.
    func signUpEmail(email: String, password: String, agreedToTerms: Bool) async throws {
        let user = try await gateway.signUp(
            email: email, password: password, agreedToTermsAt: agreedToTerms ? Date() : nil
        )
        if let user { await handle(.signedIn(user)) }
    }

    func checkAuthRateLimit() async -> Bool {
        await edge.isSignInAllowed()
    }

    func resetPassword(email: String) async throws {
        try await gateway.sendPasswordReset(email: email)
    }

    func resendConfirmation(email: String) async throws {
        try await gateway.resendConfirmation(email: email)
    }

    // MARK: - Leaving

    /// Works offline. The account's data leaves this device, so unsent changes are
    /// sent first, and if they can't be the user is asked before losing them.
    func signOut(discardingUnsent: Bool = false) async -> SignOutResult {
        guard accountConflict == nil else {
            // The stored data belongs to someone else. Leave it alone.
            await resolveConflictByKeeping()
            return .done
        }
        debounceTask?.cancel()
        if discardingUnsent {
            syncTask?.cancel()
        } else {
            await sync()
            refreshCounts()
            if unsentCount > 0 {
                return .unsentChanges(waiting: unsentCount - refusedCount, refused: refusedCount)
            }
        }
        await syncTask?.value

        if let token = device.pushToken, isSignedIn, isNetworkAvailable {
            let gateway = gateway
            await atMost(seconds: 5) { try? await gateway.unregisterDevice(token: token) }
        }
        await endSession()
        return .done
    }

    /// Whether `deleteAccount` should be given a code from Apple. Throws when the account
    /// can't be deleted now anyway, so nobody is sent to Apple's sheet for nothing.
    func deletionNeedsAppleCode() async throws -> Bool {
        guard edge.baseURL != nil, accountConflict == nil else { throw AccountError.notAvailable }
        guard isNetworkAvailable else { throw AccountError.offline }
        return await gateway.hasAppleIdentity()
    }

    /// Throws `AccountError`. Nothing local changes unless the server confirms.
    func deleteAccount(appleCode: String? = nil) async throws {
        guard edge.baseURL != nil, accountConflict == nil else { throw AccountError.notAvailable }
        // From here on the account may be gone at any moment, and sync must ask.
        if let user = session.user { profileIds[user.id] = nil }
        do {
            try await edge.deleteAccount(accessToken: try await gateway.accessToken(), appleCode: appleCode)
        } catch {
            // The deletion can finish on the server after the answer was lost.
            guard await isAccountGone() else {
                throw (error as? SyncFailure).map(AccountError.init) ?? error
            }
        }
        await endSessionOfDeletedAccount()
    }

    /// Asks the server once, after a deletion that didn't say how it went.
    private func isAccountGone() async -> Bool {
        guard let user = session.user else { return false }
        do {
            _ = try await gateway.profileId(for: user.id)
            return false
        } catch {
            return error as? SyncFailure == .accountGone
        }
    }

    private func endSessionOfDeletedAccount() async {
        debounceTask?.cancel()
        syncTask?.cancel()
        await syncTask?.value
        await endSession()
        AnalyticsService.shared.trackAccountDeleted()
    }

    private func endSession() async {
        isEndingSession = true
        let gateway = gateway
        await atMost(seconds: 5) { await gateway.signOut() }
        await handle(.signedOut)
        await purchases.identify(nil)
        if let context = mainContext {
            do {
                try removeLocalData(in: context)
            } catch {
                AnalyticsService.shared.trackError("sign_out_wipe", error: error)
            }
        }
        accountConflict = nil
        isEndingSession = false
    }

    /// Leaving shouldn't hang on a bad connection. Both calls made this way have
    /// already done their local part, or are covered by `DeviceTraces.clear()`.
    private func atMost(seconds: Double, _ operation: @escaping @Sendable () async -> Void) async {
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await operation() }
            group.addTask { try? await Task.sleep(for: .seconds(seconds)) }
            await group.next()
            group.cancelAll()
        }
    }

    private func removeLocalData(in context: ModelContext) throws {
        try TrackerStore.wipe(in: context)
        profileIds = [:]
        lastSyncedAt = nil
        lastFailure = nil
        unsentCount = 0
        refusedCount = 0
        device.clear()
        reminders.forgetTrackers()
        announceChange()
    }

    // MARK: - Push token

    func registerDeviceToken(_ token: String) async {
        device.pushToken = token
        await registerStoredPushToken()
    }

    private func registerStoredPushToken() async {
        guard isSignedIn, accountConflict == nil, let token = device.pushToken else { return }
        do {
            try await gateway.registerDevice(token: token, name: device.deviceName)
        } catch {
            AnalyticsService.shared.trackError("device_token_register_failed", error: error)
        }
    }

    // MARK: - Sync

    /// The account may hold rows this phone has never seen, which nothing done here
    /// could change.
    var awaitsFirstSync: Bool {
        guard isSignedIn, let context = mainContext, let state = try? SyncState.existing(in: context) else {
            return false
        }
        return state.ownerAuthId != nil && state.lastSyncedAt == nil
    }

    /// Call after every local write. Screens, reminders and widgets update at once;
    /// the server hears about it shortly.
    func localDataChanged() {
        refreshCounts()
        announceChange()
        scheduleSync()
    }

    /// Waits a moment so a burst of edits goes together.
    func scheduleSync() {
        guard isSignedIn else { return }
        debounceTask?.cancel()
        debounceTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            self?.syncNow()
        }
    }

    func syncNow() {
        Task { await sync() }
    }

    /// Does nothing when nobody is signed in: that is a normal way to use the app.
    func sync() async {
        guard let user = session.user, accountConflict == nil, let context = mainContext else { return }
        guard isNetworkAvailable else {
            lastFailure = .offline
            return
        }
        guard !isSyncing else {
            needsAnotherPass = true
            await syncTask?.value
            return
        }
        // Claimed before the first await, so two callers can't both get past here.
        isSyncing = true
        let task = Task {
            repeat {
                needsAnotherPass = false
                await runPass(for: user, in: context)
            } while needsAnotherPass && lastFailure == nil && !Task.isCancelled
            isSyncing = false
        }
        syncTask = task
        await task.value
    }

    private func runPass(for user: AuthUser, in context: ModelContext) async {
        do {
            let report: SyncEngine.Report
            do {
                report = try await attemptPass(for: user, in: context)
            } catch SyncFailure.unauthorized {
                // The token can be refused while it still looks valid here. If a new
                // one is refused too, or can't be had, the session is over.
                try await gateway.refreshSession()
                report = try await attemptPass(for: user, in: context)
            }
            lastFailure = nil
            lastSyncedAt = try SyncState.existing(in: context)?.lastSyncedAt
            await sendReminderProfile(for: user)
            for (old, new) in report.newTrackerIds { reminders.moveTracker(old, to: new) }
            for reason in report.rejections {
                AnalyticsService.shared.trackError("sync_row_rejected", error: SyncFailure.rowRejected(reason))
            }
        } catch {
            let failure = error as? SyncFailure ?? (error is CancellationError ? .cancelled : .permanent("local"))
            lastFailure = failure
            switch failure {
            case .unauthorized: await handle(.signedOut)
            case .accountGone:
                // Deleted with the answer lost, or from another device. Nothing is
                // left on the server to keep this data in step with.
                needsAnotherPass = false
                await endSession()
                AnalyticsService.shared.trackError("sync_failed", error: error)
            case .cancelled, .offline: break
            default: AnalyticsService.shared.trackError("sync_failed", error: error)
            }
        }
        refreshCounts()
        announceChange()
    }

    /// The server's daily summary needs the user's time zone, hour and on/off switch.
    /// Goes with a sync, so a change made offline is sent later like everything else.
    private func sendReminderProfile(for user: AuthUser) async {
        let profile = reminders.profile()
        let mark = "\(user.id.uuidString) \(profile)"
        guard reminders.sentProfile != mark else { return }
        do {
            try await gateway.updateReminderProfile(profile, for: user.id)
            reminders.sentProfile = mark
        } catch {
            AnalyticsService.shared.trackError("reminder_profile", error: error)
        }
    }

    private func attemptPass(for user: AuthUser, in context: ModelContext) async throws -> SyncEngine.Report {
        let gateway = gateway
        // Makes sure the requests below carry a live token. Without one they would
        // go out as an anonymous visitor and fail in misleading ways.
        _ = try await retry.run { try await gateway.accessToken() }
        let userId: UUID
        if let known = profileIds[user.id] {
            userId = known
        } else {
            userId = try await retry.run { try await gateway.profileId(for: user.id) }
            profileIds[user.id] = userId
        }
        return try await SyncEngine(context: context, backend: gateway, retry: retry)
            .run(authId: user.id, userId: userId)
    }

    private func refreshCounts() {
        guard let context = mainContext else { return }
        unsentCount = (try? TrackerStore.unsentCount(in: context)) ?? 0
        refusedCount = (try? TrackerStore.refusedCount(in: context)) ?? 0
    }

    // MARK: - Refused changes

    /// Sends refused changes again, for when what stood in their way has changed.
    func retryRefusedChanges() async {
        guard let context = mainContext else { return }
        await syncTask?.value
        do {
            try TrackerStore.retryRefused(in: context)
        } catch {
            AnalyticsService.shared.trackError("refused_retry", error: error)
        }
        refreshCounts()
        await sync()
    }

    /// Drops refused changes and reads the account again, so this phone shows what
    /// the server has.
    func discardRefusedChanges() async {
        guard let context = mainContext else { return }
        // A pass in flight would put its cursors back over the reset.
        await syncTask?.value
        do {
            try TrackerStore.discardRefused(in: context)
        } catch {
            AnalyticsService.shared.trackError("refused_discard", error: error)
        }
        refreshCounts()
        announceChange()
        await sync()
    }

    private func announceChange() {
        NotificationCenter.default.post(name: .localDataDidChange, object: nil)
        device.reloadWidgets()
    }

    // MARK: - Network

    private func startNetworkMonitoring() {
        networkMonitor.pathUpdateHandler = { [weak self] path in
            let isAvailable = path.status == .satisfied
            Task { @MainActor in self?.networkDidChange(isAvailable: isAvailable) }
        }
        networkMonitor.start(queue: DispatchQueue(label: "com.pearsonmedia.lastlogged.network"))
    }

    func networkDidChange(isAvailable: Bool) {
        let returned = isAvailable && !isNetworkAvailable
        isNetworkAvailable = isAvailable
        if returned { syncNow() }
    }
}
