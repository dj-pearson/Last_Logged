import Foundation
import SwiftData
import XCTest
@testable import LastLogged

let instantRetry = RetryPolicy(sleep: { _ in })

/// Waits for something another task does: polls `condition` until it holds or
/// `timeout` has passed, and says which.
@MainActor
func eventually(timeout: Duration = .seconds(10), _ condition: () -> Bool) async -> Bool {
    let clock = ContinuousClock()
    let deadline = clock.now + timeout
    while !condition() {
        guard clock.now < deadline else { return false }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return true
}

/// Stands in for Postgres behind PostgREST, following docs/platform-contract.md:
/// it stamps `updated_at` with its own clock, drops upserts that are older than
/// what it has, works `last_completed_at` out from the logs and leaves omitted columns alone. Rows are kept as JSON, so what
/// the app encodes is what the tests see.
@MainActor
final class FakeDatabase {
    typealias Row = [String: Any]

    struct Push {
        let table: SyncTable
        let ids: [UUID]
    }

    private(set) var pushes: [Push] = []
    private(set) var pullCount = 0
    var pullFailures: [SyncTable: [SyncFailure]] = [:]
    var pushFailures: [SyncTable: [SyncFailure]] = [:]
    /// Rows the server refuses however often they are sent.
    var refusedIds: Set<UUID> = []
    /// Runs after a push has arrived and before the app hears back.
    var duringPush: ((SyncTable) -> Void)?

    private var tables: [SyncTable: [UUID: Row]] = [:]
    private var clock: Date

    init(clock: Date = Date()) {
        self.clock = clock
    }

    func rows(_ table: SyncTable) -> [Row] {
        Array(tables[table, default: [:]].values)
    }

    func liveRows(_ table: SyncTable) -> [Row] {
        rows(table).filter { $0["deleted_at"] is NSNull }
    }

    func row(_ table: SyncTable, _ id: UUID) -> Row? {
        tables[table]?[id]
    }

    func resetCounters() {
        pushes = []
        pullCount = 0
    }

    func store<R: SyncRow>(_ incoming: [R]) throws {
        for row in incoming {
            let data = try JSONEncoder().encode(row)
            var json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? Row)
            if let existing = tables[R.table]?[row.id] {
                let edit = try XCTUnwrap(SyncDate.date(from: existing["client_updated_at"] as? String ?? ""))
                guard row.clientUpdatedAt >= edit else { continue }
                json = existing.merging(json) { _, new in new }
            }
            json["updated_at"] = tick()
            tables[R.table, default: [:]][row.id] = json
            if R.table == .trackers { deriveLastCompleted(row.id) }
        }
        for trackerId in Set(incoming.compactMap { ($0 as? LogRow)?.trackerItemId }) {
            if deriveLastCompleted(trackerId) { tables[.trackers]?[trackerId]?["updated_at"] = tick() }
        }
    }

    private func tick() -> String {
        clock.addTimeInterval(0.01)
        // Microseconds and a numeric offset, as Postgres prints them.
        return SyncDate.string(from: clock).replacingOccurrences(of: "Z", with: "123+00:00")
    }

    /// Whatever the client sent, as the triggers in the sync migration do. True if it changed.
    @discardableResult
    private func deriveLastCompleted(_ trackerId: UUID) -> Bool {
        guard let tracker = tables[.trackers]?[trackerId] else { return false }
        let id = trackerId.uuidString.lowercased()
        // Every time is written the same way, so they sort as text.
        let newest = liveRows(.logs)
            .filter { ($0["tracker_item_id"] as? String)?.lowercased() == id }
            .compactMap { $0["completed_at"] as? String }.max()
        guard newest != tracker["last_completed_at"] as? String else { return false }
        tables[.trackers]?[trackerId]?["last_completed_at"] = newest ?? NSNull()
        return true
    }

    /// The weekly job that forgets rows deleted more than 90 days ago.
    func purgeTombstones() {
        for table in SyncTable.allCases {
            tables[table] = tables[table]?.filter { $0.value["deleted_at"] is NSNull }
        }
    }

    func pull<R: SyncRow>(_: R.Type, userId: UUID, from position: PullPosition, limit: Int) throws -> [R] {
        pullCount += 1
        if let failure = pullFailures[R.table]?.popFirst() { throw failure }
        let all = try rows(R.table).map {
            try JSONDecoder().decode(R.self, from: JSONSerialization.data(withJSONObject: $0))
        }
        func key(_ row: R) -> (Date, String) { (row.updatedAt!.date, row.id.uuidString) }
        let sorted = all.filter { row in
            guard row.userId == userId else { return false }
            switch position {
            case .beginning: return true
            case .since(let date): return row.updatedAt!.date >= date
            case .after(let stamp, let id): return key(row) > (stamp.date, id.uuidString)
            }
        }.sorted { key($0) < key($1) }
        return Array(sorted.prefix(limit))
    }

    func push<R: SyncRow>(_ rows: [R]) throws {
        pushes.append(Push(table: R.table, ids: rows.map(\.id)))
        if let failure = pushFailures[R.table]?.popFirst() { throw failure }
        if rows.contains(where: { refusedIds.contains($0.id) }) { throw SyncFailure.rowRejected("23514") }
        // Row level security: an upsert can't take over another account's row.
        if rows.contains(where: { row in
            guard let owner = tables[R.table]?[row.id]?["user_id"] as? String else { return false }
            return UUID(uuidString: owner) != row.userId
        }) {
            throw SyncFailure.rowRejected(SyncFailure.ownedElsewhere)
        }
        try store(rows)
        duringPush?(R.table)
    }
}

private extension Array {
    mutating func popFirst() -> Element? {
        isEmpty ? nil : removeFirst()
    }
}

@MainActor
final class FakeGateway: AccountGateway {
    nonisolated let events: AsyncStream<AuthEvent>
    let database: FakeDatabase

    var nextUser: AuthUser?
    var tokenFailure: SyncFailure?
    var refreshFailure: SyncFailure?
    var beforeToken: (() async -> Void)?
    private(set) var tokenRequests = 0
    private(set) var refreshes = 0
    private(set) var calls: [String] = []
    private(set) var devices: [String] = []
    private(set) var reminderProfiles: [ReminderProfile] = []
    var profileFailure: SyncFailure?
    /// Accounts whose deletion went through on the server.
    var deletedAccounts: Set<UUID> = []
    private var profiles: [UUID: UUID] = [:]

    init(database: FakeDatabase) {
        self.database = database
        events = AsyncStream { $0.finish() }
    }

    func setProfile(_ profile: UUID, for authId: UUID) { profiles[authId] = profile }

    func accessToken() async throws -> String {
        tokenRequests += 1
        await beforeToken?()
        if let tokenFailure { throw tokenFailure }
        return "token"
    }

    func refreshSession() async throws {
        refreshes += 1
        if let refreshFailure { throw refreshFailure }
    }

    func signInWithApple(idToken: String, nonce: String, fullName: String?) async throws -> AuthUser {
        try XCTUnwrap(nextUser)
    }

    var usesApple = false
    func hasAppleIdentity() async -> Bool { usesApple }

    var signInFailure: (any Error)?
    func signIn(email: String, password: String) async throws -> AuthUser {
        if let signInFailure { throw signInFailure }
        return try XCTUnwrap(nextUser)
    }
    func signUp(email: String, password: String, agreedToTermsAt: Date?) async throws -> AuthUser? { nextUser }
    var emailFailure: (any Error)?
    func sendPasswordReset(email: String) async throws {
        if let emailFailure { throw emailFailure }
        calls.append("reset \(email)")
    }
    func resendConfirmation(email: String) async throws {
        if let emailFailure { throw emailFailure }
        calls.append("resend \(email)")
    }
    func signOut() async { calls.append("signOut") }

    func profileId(for authId: UUID) async throws -> UUID {
        if deletedAccounts.contains(authId) { throw SyncFailure.accountGone }
        if let known = profiles[authId] { return known }
        let id = UUID()
        profiles[authId] = id
        return id
    }

    func updateReminderProfile(_ profile: ReminderProfile, for authId: UUID) async throws {
        if let profileFailure { throw profileFailure }
        reminderProfiles.append(profile)
    }

    func registerDevice(token: String, name: String) async throws {
        calls.append("register")
        devices.append(token)
    }

    func unregisterDevice(token: String) async throws {
        calls.append("unregister")
        devices.removeAll { $0 == token }
    }

    func pull<Row: SyncRow>(
        _ type: Row.Type, userId: UUID, from position: PullPosition, limit: Int
    ) async throws -> [Row] {
        try database.pull(type, userId: userId, from: position, limit: limit)
    }

    func push<Row: SyncRow>(_ rows: [Row]) async throws {
        try database.push(rows)
    }
}

@MainActor
final class FakePurchases: PurchasesClient {
    nonisolated let tierUpdates: AsyncStream<SubscriptionTier>
    private let continuation: AsyncStream<SubscriptionTier>.Continuation

    var user: String?
    var tiers: [String: SubscriptionTier] = [:]
    var anonymousTier = SubscriptionTier.free
    var restoredTier = SubscriptionTier.free
    var store: SubscriptionStore?
    var failure: SyncFailure?
    private(set) var logIns: [String] = []
    private(set) var logOuts = 0

    init() {
        (tierUpdates, continuation) = AsyncStream.makeStream()
    }

    func send(_ tier: SubscriptionTier) { continuation.yield(tier) }

    nonisolated func configure() {}
    func identifiedUser() async -> String? { user }

    func currentTier() async throws -> SubscriptionTier {
        if let failure { throw failure }
        return user.flatMap { tiers[$0] } ?? anonymousTier
    }

    func currentStore() async throws -> SubscriptionStore? {
        if let failure { throw failure }
        return store
    }

    func logIn(_ appUserId: String) async throws -> SubscriptionTier {
        if let failure { throw failure }
        logIns.append(appUserId)
        user = appUserId
        return tiers[appUserId] ?? .free
    }

    func logOut() async throws -> SubscriptionTier {
        if let failure { throw failure }
        logOuts += 1
        user = nil
        return .free
    }

    func restore() async throws -> SubscriptionTier {
        if let failure { throw failure }
        return restoredTier
    }

    var available: [PlanOffer] = []
    var outcome = PurchaseOutcome.cancelled
    private(set) var bought: [Plan] = []

    func offers() async throws -> [PlanOffer] {
        if let failure { throw failure }
        return available
    }

    func purchase(_ plan: Plan) async throws -> PurchaseOutcome {
        if let purchaseFailure { throw purchaseFailure }
        bought.append(plan)
        return outcome
    }

    var purchaseFailure: PurchaseFailure?
}

/// An in-memory stand-in for the Keychain.
final class CacheBox: @unchecked Sendable {
    private let lock = NSLock()
    private var tier: SubscriptionTier

    init(_ tier: SubscriptionTier = .free) { self.tier = tier }

    var value: SubscriptionTier { lock.withLock { tier } }
    var cache: EntitlementCache {
        EntitlementCache(load: { self.value }, save: { new in self.lock.withLock { self.tier = new } })
    }
}

@MainActor
final class FakeDevice: DeviceTraces {
    var pushToken: String?
    var deviceName: String { "Test iPhone" }
    private(set) var clears = 0
    private(set) var tokenRequests = 0

    func requestPushToken() async { tokenRequests += 1 }
    func clear() { clears += 1 }
    private(set) var widgetReloads = 0
    func reloadWidgets() { widgetReloads += 1 }
}

extension ReminderPreferences {
    /// Settings nobody else reads.
    static func scratch() -> ReminderPreferences {
        ReminderPreferences(defaults: UserDefaults(suiteName: "test-\(UUID().uuidString)")!)
    }
}

/// One phone: its own database, signed in to a shared server.
@MainActor
struct Phone {
    let container: ModelContainer
    let gateway: FakeGateway
    let purchases = FakePurchases()
    let device = FakeDevice()
    let reminders = ReminderPreferences.scratch()
    let service: SupabaseService

    var context: ModelContext { container.mainContext }

    init(_ database: FakeDatabase, seeded: Bool = true, edge: EdgeFunctions = EdgeFunctions(baseURL: nil)) throws {
        container = try LocalStore.makeInMemoryContainer()
        gateway = FakeGateway(database: database)
        service = SupabaseService(
            gateway: gateway,
            edge: edge,
            purchases: RevenueCatService(client: purchases, cache: CacheBox().cache),
            device: device,
            reminders: reminders,
            retry: instantRetry
        )
        if seeded { try DataSeeder.seedDefaultCategoriesIfNeeded(modelContext: container.mainContext) }
        service.start(container: container, monitorsNetwork: false)
    }

    /// Signs in and waits for the sync that follows.
    func signIn(_ account: Account) async {
        gateway.setProfile(account.profileId, for: account.user.id)
        await service.handle(.signedIn(account.user))
        await service.sync()
    }

    func addTracker(_ name: String, interval: Int? = nil, now: Date = Date()) throws -> TrackerItem {
        let category = try XCTUnwrap(context.fetch(TrackerStore.liveCategories()).first)
        let item = TrackerItem(name: name, categoryId: category.id, reminderIntervalDays: interval, updatedAt: now)
        context.insert(item)
        try context.save()
        return item
    }

    func trackers() throws -> [TrackerItem] { try context.fetch(TrackerStore.liveTrackers()) }
    func logs() throws -> [CompletionLog] { try context.fetch(TrackerStore.liveLogs()) }
    func categories() throws -> [TrackerCategory] { try context.fetch(TrackerStore.liveCategories()) }
}

struct Account {
    let user = AuthUser(id: UUID(), email: "someone@example.com")
    let profileId = UUID()
}
