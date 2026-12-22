import RevenueCat
import StoreKit
import StoreKitTest
import XCTest
@testable import LastLogged

@MainActor
final class PaywallTests: XCTestCase {
    private let client = FakePurchases()

    private func model() -> PaywallModel {
        PaywallModel(purchases: RevenueCatService(client: client, cache: CacheBox().cache))
    }

    private func offer(
        _ plan: Plan, _ price: Decimal, currency: String = "EUR", intro: IntroOffer? = nil
    ) -> PlanOffer {
        let period: BillingPeriod? = switch plan {
        case .annual: BillingPeriod(value: 1, unit: .year)
        case .monthly: BillingPeriod(value: 1, unit: .month)
        case .lifetime: nil
        }
        return PlanOffer(
            plan: plan, price: price, priceText: "\(price) \(currency)", currencyCode: currency, period: period, intro: intro
        )
    }

    private let trial = IntroOffer(
        kind: .freeTrial, priceText: "0 EUR", period: BillingPeriod(value: 1, unit: .week), periodCount: 1
    )

    // MARK: - Words

    func testATrialIsMentionedOnlyWhenThereIsOne() {
        let without = offer(.annual, 25)
        XCTAssertNil(without.introLine)
        XCTAssertEqual(without.buttonTitle, "Subscribe")
        XCTAssertFalse(without.terms.localizedCaseInsensitiveContains("free"))
        XCTAssertFalse(without.terms.localizedCaseInsensitiveContains("trial"))
        XCTAssertTrue(without.terms.contains("25 EUR per year"))
        XCTAssertTrue(without.terms.contains("Renews automatically"))

        let with = offer(.annual, 25, intro: trial)
        XCTAssertEqual(with.introLine, "1 week free to start")
        XCTAssertEqual(with.buttonTitle, "Start Free Trial")
        XCTAssertTrue(with.terms.hasPrefix("Free for 1 week, then 25 EUR per year."), with.terms)
    }

    func testAPaidIntroductionIsNotCalledFree() {
        let intro = IntroOffer(
            kind: .payAsYouGo, priceText: "1 EUR", period: BillingPeriod(value: 1, unit: .month), periodCount: 3
        )
        let offer = offer(.monthly, 4, intro: intro)
        XCTAssertEqual(offer.introLine, "1 EUR every 1 month for the first 3 months")
        XCTAssertEqual(offer.buttonTitle, "Subscribe")
        XCTAssertFalse(offer.hasFreeTrial)
    }

    func testLifetimeNeverRenews() {
        let lifetime = offer(.lifetime, 60)
        XCTAssertEqual(lifetime.priceLine, "60 EUR, paid once")
        XCTAssertEqual(lifetime.buttonTitle, "Buy Lifetime Access")
        XCTAssertTrue(lifetime.terms.contains("never renews"))
    }

    func testTheSavingComesFromThePrices() {
        XCTAssertEqual(PlanOffer.annualSaving(in: [offer(.annual, 24.99), offer(.monthly, 3.99)]), 47)
        XCTAssertNil(PlanOffer.annualSaving(in: [offer(.annual, 24.99)]))
        XCTAssertNil(PlanOffer.annualSaving(in: [offer(.annual, 60), offer(.monthly, 4)]), "it costs more")
        XCTAssertNil(PlanOffer.annualSaving(in: [offer(.annual, 24.99), offer(.monthly, 3.99, currency: "USD")]))
    }

    // MARK: - Loading

    func testNoPricesAreShownUntilTheStoreAnswers() async {
        let model = model()
        client.failure = .offline
        await model.load()
        guard case .failed = model.state else { return XCTFail("\(model.state)") }
        XCTAssertNil(model.selectedOffer)

        client.failure = nil
        await model.load()
        guard case .failed = model.state else { return XCTFail("an empty store is not a paywall") }

        client.available = [offer(.lifetime, 60), offer(.monthly, 4)]
        await model.load()
        XCTAssertEqual(model.offers.map(\.plan), [.monthly, .lifetime])
        XCTAssertEqual(model.selected, .monthly, "annual isn't on sale")
    }

    // MARK: - Buying

    func testBuying() async {
        let model = model()
        client.available = [offer(.annual, 25)]
        await model.load()

        client.outcome = .cancelled
        await model.buy()
        XCTAssertNil(model.outcome)
        XCTAssertNil(model.message, "changing your mind isn't an error")

        client.purchaseFailure = .notAllowed
        await model.buy()
        XCTAssertNil(model.outcome)
        XCTAssertEqual(model.message, PurchaseFailure.notAllowed.localizedDescription)

        client.purchaseFailure = nil
        client.outcome = .pending
        await model.buy()
        XCTAssertEqual(model.outcome, .pending)
        XCTAssertNil(model.message)

        client.outcome = .purchased(.premium)
        await model.buy()
        XCTAssertEqual(model.outcome, .purchased)
        XCTAssertEqual(client.bought, [.annual, .annual, .annual])
        XCTAssertFalse(model.isBusy)
    }

    func testRestoring() async {
        let model = model()
        await model.restore()
        XCTAssertNil(model.outcome)
        XCTAssertNotNil(model.message)
        client.restoredTier = .lifetime
        await model.restore()
        XCTAssertEqual(model.outcome, .restored)
        XCTAssertNil(model.message)
    }

    func testStoreErrorsAreExplained() {
        XCTAssertEqual(PurchaseFailure(ErrorCode.networkError), .offline)
        XCTAssertEqual(PurchaseFailure(ErrorCode.purchaseNotAllowedError), .notAllowed)
        XCTAssertEqual(PurchaseFailure(ErrorCode.receiptAlreadyInUseError), .ownedByAnotherAccount)
        XCTAssertEqual(PurchaseFailure(URLError(.badURL)), .other)
    }

    // MARK: - Against StoreKit itself

    /// Reads LastLogged.storekit through StoreKit and RevenueCat's own types, so the
    /// mapping is tested on real products and not only on ones made up here.
    func testOffersFromStoreKitProducts() async throws {
        // storekitd drops the file, without an error, while it still thinks the app isn't
        // a development install. So each try hands it over again.
        var session: SKTestSession?
        var products: [Product] = []
        for _ in 0..<10 where products.isEmpty {
            session = try SKTestSession(configurationFileNamed: "LastLogged")
            session?.disableDialogs = true
            products = try await Product.products(for: Plan.allCases.map(\.productId))
            if products.isEmpty { try await Task.sleep(for: .seconds(2)) }
        }
        defer { session?.clearTransactions() }
        XCTAssertEqual(products.count, 3)
        func offers(isEligible: Bool) -> [PlanOffer] {
            products.compactMap { PlanOffer(product: StoreProduct(sk2Product: $0), isEligibleForIntro: isEligible) }
        }

        let eligible = offers(isEligible: true)
        let annual = try XCTUnwrap(eligible.first { $0.plan == .annual })
        XCTAssertEqual(annual.period, BillingPeriod(value: 1, unit: .year))
        XCTAssertEqual(annual.price, Decimal(string: "24.99"))
        XCTAssertTrue(annual.priceText.contains("24.99"), annual.priceText)
        XCTAssertTrue(annual.hasFreeTrial)
        XCTAssertEqual(annual.intro?.totalLength.unit == .day ? 7 : 1, annual.intro?.totalLength.value)
        XCTAssertEqual(PlanOffer.annualSaving(in: eligible), 47)
        let lifetime = try XCTUnwrap(eligible.first { $0.plan == .lifetime })
        XCTAssertNil(lifetime.period)
        XCTAssertNil(lifetime.intro)

        for offer in offers(isEligible: false) {
            XCTAssertNil(offer.intro, "used up already")
            XCTAssertFalse(offer.terms.localizedCaseInsensitiveContains("trial"))
        }
    }
}
