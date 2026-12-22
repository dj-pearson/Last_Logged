import XCTest
@testable import LastLogged

@MainActor
final class RevenueCatServiceTests: XCTestCase {
    private let client = FakePurchases()
    private let userId = UUID()

    private func service(cached: SubscriptionTier = .free) -> (RevenueCatService, CacheBox) {
        let box = CacheBox(cached)
        return (RevenueCatService(client: client, cache: box.cache), box)
    }

    func testIdentifiesWithTheLowercaseAuthIdOnce() async {
        let (service, box) = service()
        client.tiers[userId.uuidString.lowercased()] = .premium
        await service.identify(userId)
        await service.identify(userId)
        XCTAssertEqual(client.logIns, [userId.uuidString.lowercased()])
        XCTAssertTrue(service.isPremium)
        XCTAssertEqual(box.value, .premium)
    }

    func testSignOutGoesBackToAnonymousAndFree() async {
        let (service, box) = service()
        client.tiers[userId.uuidString.lowercased()] = .lifetime
        await service.identify(userId)
        await service.identify(nil)
        await service.identify(nil)
        XCTAssertEqual(client.logOuts, 1)
        XCTAssertFalse(service.isPremium)
        XCTAssertEqual(box.value, .free)
    }

    func testAFailedSignOutStillDropsTheSubscription() async {
        let (service, _) = service()
        client.tiers[userId.uuidString.lowercased()] = .premium
        await service.identify(userId)
        client.failure = .offline
        await service.identify(nil)
        XCTAssertFalse(service.isPremium)
    }

    func testKnowsWhereTheSubscriptionWasBought() async {
        let (service, _) = service(cached: .premium)
        await service.refreshStore()
        XCTAssertEqual(service.subscriptionStore, .appStore, "no answer leaves Apple's sheet in place")
        client.store = .googlePlay
        await service.refreshStore()
        XCTAssertEqual(service.subscriptionStore, .googlePlay)
        client.failure = .offline
        await service.refreshStore()
        XCTAssertEqual(service.subscriptionStore, .googlePlay)
    }

    func testRestoreUpdatesTheTier() async throws {
        let (service, _) = service()
        client.restoredTier = .premium
        try await service.restorePurchases()
        XCTAssertEqual(service.subscriptionTier, .premium)
    }

    func testTheCachedTierHoldsUntilRevenueCatAnswers() async {
        client.failure = .offline
        let (service, _) = service(cached: .premium)
        XCTAssertTrue(service.isPremium)
        await service.refreshSubscriptionStatus()
        XCTAssertTrue(service.isPremium, "a failed refresh is not an answer")

        client.failure = nil
        await service.refreshSubscriptionStatus()
        XCTAssertFalse(service.isPremium)
    }

    func testUpdatesFromTheSDKAreApplied() async {
        let (service, _) = service()
        service.configure()
        client.anonymousTier = .premium
        client.send(.premium)
        for _ in 0..<200 where !service.isPremium { try? await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(service.isPremium)
    }
}
