import Foundation
import Observation

@MainActor
@Observable
final class PaywallModel {
    enum State: Equatable {
        case loading
        case ready([PlanOffer])
        case failed(String)
    }

    /// Replaces the plans once there is nothing left to choose.
    enum Outcome: Equatable {
        case purchased
        case restored
        /// Ask to Buy, or a bank check. Premium turns on by itself when it clears.
        case pending
    }

    private(set) var state = State.loading
    private(set) var outcome: Outcome?
    private(set) var isBusy = false
    private(set) var message: String?
    var selected = Plan.annual

    @ObservationIgnored private let purchases: RevenueCatService

    init(purchases: RevenueCatService = .shared) {
        self.purchases = purchases
    }

    var offers: [PlanOffer] {
        if case .ready(let offers) = state { return offers }
        return []
    }

    var selectedOffer: PlanOffer? { offers.first { $0.plan == selected } }

    func load() async {
        state = .loading
        message = nil
        do {
            let offers = try await purchases.offers()
            guard !offers.isEmpty else {
                state = .failed(PurchaseFailure.unavailable.localizedDescription)
                return
            }
            if !offers.contains(where: { $0.plan == selected }) { selected = offers[0].plan }
            state = .ready(offers)
        } catch {
            let failure = PurchaseFailure(error)
            // "The App Store couldn't complete that" is about a purchase. Nobody bought anything yet.
            state = .failed(
                failure == .other
                    ? String(localized: "We couldn't load the plans from the App Store. Please try again.")
                    : failure.localizedDescription
            )
        }
    }

    func buy() async {
        guard let offer = selectedOffer, !isBusy else { return }
        await run {
            switch try await purchases.purchase(offer.plan) {
            case .purchased(.free):
                // Paid, but the store hasn't connected it to Premium.
                message = String(localized: "Your purchase went through, but Premium hasn't turned on yet. Try Restore Purchases in a few minutes.")
            case .purchased:
                outcome = .purchased
                AnalyticsService.shared.trackPaywallConverted()
                if offer.hasFreeTrial { AnalyticsService.shared.trackTrialStarted() }
            case .pending:
                outcome = .pending
            case .cancelled:
                break
            }
        }
    }

    func restore() async {
        guard !isBusy else { return }
        await run {
            try await purchases.restorePurchases()
            if purchases.isPremium {
                outcome = .restored
            } else {
                message = String(localized: "We found no Premium purchase for this Apple Account. Check that you're signed in to the App Store with the account you bought it with.")
            }
        }
    }

    private func run(_ action: () async throws -> Void) async {
        isBusy = true
        message = nil
        do {
            try await action()
        } catch {
            message = PurchaseFailure(error).localizedDescription
        }
        isBusy = false
    }
}
