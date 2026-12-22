import Foundation
import RevenueCat

/// Why the store said no, in words a person can act on. The SDK's own messages are
/// written for developers.
enum PurchaseFailure: LocalizedError, Equatable {
    case offline
    case notAllowed
    case ownedByAnotherAccount
    case unavailable
    case other

    init(_ error: any Error) {
        if let failure = error as? PurchaseFailure {
            self = failure
            return
        }
        switch error as? ErrorCode {
        case .networkError, .offlineConnectionError: self = .offline
        case .purchaseNotAllowedError: self = .notAllowed
        case .receiptAlreadyInUseError: self = .ownedByAnotherAccount
        case .productNotAvailableForPurchaseError, .configurationError, .invalidCredentialsError:
            self = .unavailable
        default: self = .other
        }
    }

    var errorDescription: String? {
        switch self {
        case .offline:
            return String(localized: "We couldn't reach the App Store. Check your connection and try again.")
        case .notAllowed:
            return String(localized: "Purchases are turned off on this device. Check Screen Time in the Settings app.")
        case .ownedByAnotherAccount:
            return String(localized: "This purchase belongs to another Last Logged account. Sign in to that account to use it.")
        case .unavailable:
            return String(localized: "Premium isn't available to buy right now. Please try again later.")
        case .other:
            return String(localized: "The App Store couldn't complete that. Please try again.")
        }
    }
}
