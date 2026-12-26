import Foundation
import RevenueCat

/// The three things on sale. Entitlements come from RevenueCat, not from here.
enum Plan: String, CaseIterable, Identifiable, Sendable {
    case annual
    case monthly
    case lifetime

    var id: String { rawValue }

    var productId: String {
        switch self {
        case .annual: return "premium_annual"
        case .monthly: return "premium_monthly"
        case .lifetime: return "lifetime"
        }
    }

    init?(productId: String) {
        guard let plan = Self.allCases.first(where: { $0.productId == productId }) else { return nil }
        self = plan
    }
}

struct BillingPeriod: Equatable, Sendable {
    enum Unit: Sendable { case day, week, month, year }

    let value: Int
    let unit: Unit
}

/// A discount for new subscribers that this user can still get.
struct IntroOffer: Equatable, Sendable {
    enum Kind: Sendable { case freeTrial, payUpFront, payAsYouGo }

    let kind: Kind
    let priceText: String
    let period: BillingPeriod
    /// `payAsYouGo` charges once per period this many times.
    let periodCount: Int

    var totalLength: BillingPeriod { BillingPeriod(value: period.value * periodCount, unit: period.unit) }
}

/// One plan as the App Store sells it to this user, in their currency.
struct PlanOffer: Identifiable, Equatable, Sendable {
    let plan: Plan
    let price: Decimal
    let priceText: String
    let currencyCode: String?
    /// nil for a one-time purchase.
    let period: BillingPeriod?
    let intro: IntroOffer?

    var id: Plan { plan }
    var hasFreeTrial: Bool { intro?.kind == .freeTrial }
}

extension PlanOffer {
    /// - Parameter isEligibleForIntro: Apple allows one introductory offer per
    ///   subscription group, so a product having one doesn't mean this user gets it.
    init?(product: StoreProduct, isEligibleForIntro: Bool) {
        guard let plan = Plan(productId: product.productIdentifier) else { return nil }
        self.init(
            plan: plan,
            price: product.price,
            priceText: product.localizedPriceString,
            currencyCode: product.currencyCode,
            period: product.subscriptionPeriod.map(BillingPeriod.init),
            intro: isEligibleForIntro ? product.introductoryDiscount.map(IntroOffer.init) : nil
        )
    }
}

extension BillingPeriod {
    init(_ period: SubscriptionPeriod) {
        let unit: Unit
        switch period.unit {
        case .day: unit = .day
        case .week: unit = .week
        case .month: unit = .month
        case .year: unit = .year
        }
        self.init(value: period.value, unit: unit)
    }
}

private extension IntroOffer {
    init(_ discount: StoreProductDiscount) {
        let kind: Kind
        switch discount.paymentMode {
        case .freeTrial: kind = .freeTrial
        case .payUpFront: kind = .payUpFront
        case .payAsYouGo: kind = .payAsYouGo
        }
        self.init(
            kind: kind,
            priceText: discount.localizedPriceString,
            period: BillingPeriod(discount.subscriptionPeriod),
            periodCount: discount.numberOfPeriods
        )
    }
}

// MARK: - Words

/// Everything the paywall says about money. Each sentence is built from the offer,
/// so it can't promise something the App Store won't honour.
extension PlanOffer {
    var title: String {
        switch plan {
        case .annual: return String(localized: "Annual")
        case .monthly: return String(localized: "Monthly")
        case .lifetime: return String(localized: "Lifetime")
        }
    }

    /// "$24.99 per year"
    var priceLine: String {
        guard let period else { return String(localized: "\(priceText), paid once") }
        guard period.value == 1 else { return String(localized: "\(priceText) every \(period.text)") }
        switch period.unit {
        case .day: return String(localized: "\(priceText) per day")
        case .week: return String(localized: "\(priceText) per week")
        case .month: return String(localized: "\(priceText) per month")
        case .year: return String(localized: "\(priceText) per year")
        }
    }

    /// Shown under the price. nil when there is no introductory offer.
    var introLine: String? {
        guard let intro else { return nil }
        switch intro.kind {
        case .freeTrial: return String(localized: "\(intro.totalLength.text) free to start")
        case .payUpFront: return String(localized: "\(intro.priceText) for the first \(intro.totalLength.text)")
        case .payAsYouGo:
            return String(localized: "\(intro.priceText) every \(intro.period.text) for the first \(intro.totalLength.text)")
        }
    }

    var buttonTitle: String {
        if period == nil { return String(localized: "Buy Lifetime Access") }
        return hasFreeTrial ? String(localized: "Start Free Trial") : String(localized: "Subscribe")
    }

    /// What will be charged, when, and how to stop it.
    var terms: String {
        guard period != nil else {
            return String(localized: "One payment of \(priceText). It isn't a subscription and never renews.")
        }
        guard let intro, let introLine else {
            return String(localized: "\(priceLine). Renews automatically until you cancel. Cancel any time in your App Store subscriptions, and you keep Premium until the end of the period you've paid for.")
        }
        if intro.kind == .freeTrial {
            return String(localized: "Free for \(intro.totalLength.text), then \(priceLine). Renews automatically until you cancel. Cancel in your App Store subscriptions at least a day before the trial ends and you won't be charged.")
        }
        return String(localized: "\(introLine), then \(priceLine). Renews automatically until you cancel. Cancel any time in your App Store subscriptions.")
    }

    /// How much less a year costs than twelve months, in whole percent, or nil if
    /// that can't be worked out from what the store sent.
    static func annualSaving(in offers: [PlanOffer]) -> Int? {
        guard let annual = offers.first(where: { $0.plan == .annual }),
              let monthly = offers.first(where: { $0.plan == .monthly }),
              annual.period == BillingPeriod(value: 1, unit: .year),
              monthly.period == BillingPeriod(value: 1, unit: .month),
              annual.currencyCode == monthly.currencyCode, monthly.price > 0 else { return nil }
        let year = NSDecimalNumber(decimal: monthly.price * 12).doubleValue
        let percent = Int(((year - NSDecimalNumber(decimal: annual.price).doubleValue) / year * 100).rounded(.down))
        return percent > 0 ? percent : nil
    }
}

extension BillingPeriod {
    /// "7 days", in the user's language.
    var text: String {
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .full
        var components = DateComponents()
        switch unit {
        case .day:
            formatter.allowedUnits = .day
            components.day = value
        case .week:
            formatter.allowedUnits = .weekOfMonth
            components.weekOfMonth = value
        case .month:
            formatter.allowedUnits = .month
            components.month = value
        case .year:
            formatter.allowedUnits = .year
            components.year = value
        }
        return formatter.string(from: components) ?? ""
    }
}
