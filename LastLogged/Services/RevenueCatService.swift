import Foundation
import Observation
import RevenueCat
import WidgetKit

enum SubscriptionTier: String, Sendable {
    case free
    case premium
    case lifetime
}

// MARK: - The SDK, behind a protocol

/// What the app uses from RevenueCat. Every call reports the resulting tier, so
/// callers never see SDK types except the packages a paywall lists.
protocol PurchasesClient: Sendable {
    /// Tier changes the SDK reports on its own: a renewal, an expiry, a purchase
    /// approved by a parent.
    var tierUpdates: AsyncStream<SubscriptionTier> { get }

    func configure()
    /// nil while the SDK is using an anonymous id.
    func identifiedUser() async -> String?
    func currentTier() async throws -> SubscriptionTier
    func logIn(_ appUserId: String) async throws -> SubscriptionTier
    func logOut() async throws -> SubscriptionTier
    func restore() async throws -> SubscriptionTier
    /// nil when the user cancelled.
    func purchase(_ package: Package) async throws -> SubscriptionTier?
    func packages() async throws -> [Package]
}

/// Remembers the last known tier so a paying user isn't shown a paywall while the
/// first answer from RevenueCat is on its way, or while offline.
struct EntitlementCache: Sendable {
    var load: @Sendable () -> SubscriptionTier
    var save: @Sendable (SubscriptionTier) -> Void

    static let device = EntitlementCache(
        load: {
            if let raw = KeychainService.getString(forKey: "subscriptionTier") {
                return SubscriptionTier(rawValue: raw) ?? .free
            }
            // Written by versions that stored only a flag.
            return KeychainService.getBool(forKey: "isPremium") == true ? .premium : .free
        },
        save: { tier in
            KeychainService.setString(tier.rawValue, forKey: "subscriptionTier")
            KeychainService.setBool(tier != .free, forKey: "isPremium")
            // The widget can read only the app group.
            UserDefaults(suiteName: LocalStore.appGroup)?.set(tier != .free, forKey: "isPremium")
        }
    )
}

// MARK: - Service

@MainActor
@Observable
final class RevenueCatService {
    static let shared = RevenueCatService(client: RevenueCatClient(), cache: .device)

    nonisolated static let premiumMonthlyId = "premium_monthly"
    nonisolated static let premiumAnnualId = "premium_annual"
    nonisolated static let lifetimeId = "lifetime"
    nonisolated static let entitlementId = "premium"

    private(set) var subscriptionTier: SubscriptionTier
    private(set) var availablePackages: [Package] = []

    var isPremium: Bool { subscriptionTier != .free }

    @ObservationIgnored private let client: any PurchasesClient
    @ObservationIgnored private let cache: EntitlementCache
    @ObservationIgnored private var updates: Task<Void, Never>?

    init(client: any PurchasesClient, cache: EntitlementCache) {
        self.client = client
        self.cache = cache
        subscriptionTier = cache.load()
    }

    func configure() {
        client.configure()
        let stream = client.tierUpdates
        updates = Task { [weak self] in
            for await tier in stream { self?.set(tier) }
        }
        Task {
            await refreshSubscriptionStatus()
            await loadOfferings()
        }
    }

    // MARK: - Identity

    /// Ties purchases to the account, or to nobody. The server matches webhooks on
    /// this id, so it has to be the auth user id exactly as Postgres prints it.
    /// Safe to repeat: it runs at every launch, which also finishes a sign-out that
    /// happened offline.
    func identify(_ authId: UUID?) async {
        let current = await client.identifiedUser()
        let wanted = authId?.uuidString.lowercased()
        guard current != wanted else { return }
        do {
            if let wanted {
                set(try await client.logIn(wanted))
            } else {
                set(try await client.logOut())
            }
        } catch {
            // Never leave the next person with the last person's subscription.
            if wanted == nil { set(.free) }
            AnalyticsService.shared.trackError("purchases_identify", error: error)
        }
    }

    // MARK: - Purchases

    func purchase(_ package: Package) async throws -> Bool {
        guard let tier = try await client.purchase(package) else { return false }
        set(tier)
        return true
    }

    func restorePurchases() async throws {
        set(try await client.restore())
    }

    func refreshSubscriptionStatus() async {
        // On failure the cached tier stands.
        if let tier = try? await client.currentTier() { set(tier) }
    }

    func loadOfferings() async {
        if let packages = try? await client.packages() { availablePackages = packages }
    }

    private func set(_ tier: SubscriptionTier) {
        let changed = tier != subscriptionTier
        subscriptionTier = tier
        cache.save(tier)
        if changed { WidgetCenter.shared.reloadAllTimelines() }
    }
}

// MARK: - RevenueCat implementation

final class RevenueCatClient: NSObject, PurchasesClient, PurchasesDelegate {
    let tierUpdates: AsyncStream<SubscriptionTier>
    private let continuation: AsyncStream<SubscriptionTier>.Continuation

    override init() {
        (tierUpdates, continuation) = AsyncStream.makeStream()
        super.init()
    }

    func configure() {
        #if DEBUG
        Purchases.logLevel = .debug
        #else
        Purchases.logLevel = .warn
        #endif
        Purchases.configure(
            with: Configuration.Builder(withAPIKey: AppSecrets.revenueCatAPIKey)
                .with(appUserID: nil)
                .build()
        )
        Purchases.shared.delegate = self
    }

    func identifiedUser() async -> String? {
        Purchases.shared.isAnonymous ? nil : Purchases.shared.appUserID
    }

    func currentTier() async throws -> SubscriptionTier {
        Self.tier(from: try await Purchases.shared.customerInfo())
    }

    func logIn(_ appUserId: String) async throws -> SubscriptionTier {
        Self.tier(from: try await Purchases.shared.logIn(appUserId).customerInfo)
    }

    func logOut() async throws -> SubscriptionTier {
        Self.tier(from: try await Purchases.shared.logOut())
    }

    func restore() async throws -> SubscriptionTier {
        Self.tier(from: try await Purchases.shared.restorePurchases())
    }

    func purchase(_ package: Package) async throws -> SubscriptionTier? {
        let result = try await Purchases.shared.purchase(package: package)
        return result.userCancelled ? nil : Self.tier(from: result.customerInfo)
    }

    func packages() async throws -> [Package] {
        try await Purchases.shared.offerings().current?.availablePackages ?? []
    }

    func purchases(_ purchases: Purchases, receivedUpdated customerInfo: CustomerInfo) {
        continuation.yield(Self.tier(from: customerInfo))
    }

    private static func tier(from info: CustomerInfo) -> SubscriptionTier {
        guard let entitlement = info.entitlements[RevenueCatService.entitlementId], entitlement.isActive else {
            return .free
        }
        return entitlement.productIdentifier == RevenueCatService.lifetimeId ? .lifetime : .premium
    }
}
