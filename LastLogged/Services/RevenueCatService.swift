import Foundation
import Observation
import RevenueCat
import WidgetKit

enum SubscriptionTier: String, Sendable {
    case free
    case premium
    case lifetime
}

/// Where a subscription was bought, which is the only place it can be changed or cancelled.
enum SubscriptionStore: Sendable {
    case appStore
    case googlePlay
    /// Granted by us, for one. There is nothing to manage.
    case other
}

// MARK: - The SDK, behind a protocol

enum PurchaseOutcome: Equatable, Sendable {
    case purchased(SubscriptionTier)
    case cancelled
    /// Waiting for a parent or a bank. The tier arrives through `tierUpdates`.
    case pending
}

/// What the app uses from RevenueCat, without its types.
protocol PurchasesClient: Sendable {
    /// Tier changes the SDK reports on its own: a renewal, an expiry, a purchase
    /// approved by a parent.
    var tierUpdates: AsyncStream<SubscriptionTier> { get }

    func configure()
    /// nil while the SDK is using an anonymous id.
    func identifiedUser() async -> String?
    func currentTier() async throws -> SubscriptionTier
    /// nil without an active subscription.
    func currentStore() async throws -> SubscriptionStore?
    func logIn(_ appUserId: String) async throws -> SubscriptionTier
    func logOut() async throws -> SubscriptionTier
    func restore() async throws -> SubscriptionTier
    func offers() async throws -> [PlanOffer]
    func purchase(_ plan: Plan) async throws -> PurchaseOutcome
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
    static let shared: RevenueCatService = {
        #if DEBUG
        if let demo = DemoMode.current {
            // Not the device's cache, which a real run would find later.
            let tier = demo.isPremium ? SubscriptionTier.premium : .free
            return RevenueCatService(
                client: DemoPurchases(isPremium: demo.isPremium), cache: EntitlementCache(load: { tier }, save: { _ in })
            )
        }
        #endif
        return RevenueCatService(client: RevenueCatClient(), cache: .device)
    }()

    nonisolated static let entitlementId = "premium"

    private(set) var subscriptionTier: SubscriptionTier

    /// Means something only while the tier is `.premium`.
    private(set) var subscriptionStore = SubscriptionStore.appStore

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
        Task { await refreshSubscriptionStatus() }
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

    /// In the order the paywall lists them.
    func offers() async throws -> [PlanOffer] {
        let offers = try await client.offers()
        return Plan.allCases.compactMap { plan in offers.first { $0.plan == plan } }
    }

    func purchase(_ plan: Plan) async throws -> PurchaseOutcome {
        let outcome = try await client.purchase(plan)
        if case .purchased(let tier) = outcome { set(tier) }
        return outcome
    }

    func restorePurchases() async throws {
        set(try await client.restore())
    }

    func refreshSubscriptionStatus() async {
        // On failure the cached tier stands.
        if let tier = try? await client.currentTier() { set(tier) }
    }

    /// Settings asks when it opens. Without an answer, what it knew stands.
    func refreshStore() async {
        if let store = try? await client.currentStore() { subscriptionStore = store }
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

    /// Without a key the SDK stays off and nothing is for sale. It would otherwise
    /// ask the App Store about products under a key that can't work.
    func configure() {
        guard !AppSecrets.isPlaceholder(AppSecrets.revenueCatAPIKey) else { return }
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

    private var sdk: Purchases {
        get throws {
            guard Purchases.isConfigured else { throw PurchaseFailure.unavailable }
            return .shared
        }
    }

    func identifiedUser() async -> String? {
        guard let sdk = try? sdk, !sdk.isAnonymous else { return nil }
        return sdk.appUserID
    }

    func currentTier() async throws -> SubscriptionTier {
        Self.tier(from: try await sdk.customerInfo())
    }

    func currentStore() async throws -> SubscriptionStore? {
        guard let entitlement = try await sdk.customerInfo().entitlements[RevenueCatService.entitlementId],
              entitlement.isActive else { return nil }
        switch entitlement.store {
        case .appStore, .macAppStore: return .appStore
        case .playStore: return .googlePlay
        default: return .other
        }
    }

    func logIn(_ appUserId: String) async throws -> SubscriptionTier {
        Self.tier(from: try await sdk.logIn(appUserId).customerInfo)
    }

    func logOut() async throws -> SubscriptionTier {
        Self.tier(from: try await sdk.logOut())
    }

    func restore() async throws -> SubscriptionTier {
        Self.tier(from: try await sdk.restorePurchases())
    }

    func offers() async throws -> [PlanOffer] {
        let products = try await packages().map(\.storeProduct)
        // Unknown counts as not eligible: better to say nothing about a trial than to
        // promise one the App Store then doesn't give.
        let eligibility = try await sdk.checkTrialOrIntroDiscountEligibility(
            productIdentifiers: products.map(\.productIdentifier)
        )
        return products.compactMap {
            PlanOffer(product: $0, isEligibleForIntro: eligibility[$0.productIdentifier]?.status == .eligible)
        }
    }

    func purchase(_ plan: Plan) async throws -> PurchaseOutcome {
        guard let package = try await packages().first(where: {
            $0.storeProduct.productIdentifier == plan.productId
        }) else { throw PurchaseFailure.unavailable }
        do {
            let result = try await sdk.purchase(package: package)
            return result.userCancelled ? .cancelled : .purchased(Self.tier(from: result.customerInfo))
        } catch ErrorCode.paymentPendingError {
            return .pending
        } catch ErrorCode.purchaseCancelledError {
            return .cancelled
        }
    }

    private func packages() async throws -> [Package] {
        try await sdk.offerings().current?.availablePackages ?? []
    }

    func purchases(_ purchases: Purchases, receivedUpdated customerInfo: CustomerInfo) {
        continuation.yield(Self.tier(from: customerInfo))
    }

    private static func tier(from info: CustomerInfo) -> SubscriptionTier {
        guard let entitlement = info.entitlements[RevenueCatService.entitlementId], entitlement.isActive else {
            return .free
        }
        return entitlement.productIdentifier == Plan.lifetime.productId ? .lifetime : .premium
    }
}
