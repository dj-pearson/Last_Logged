#if DEBUG
import Foundation
import SwiftData

/// Launch arguments for the UI tests and the screenshots CI takes. Debug builds only.
///
///     -demo empty      as on the first launch
///     -demo trackers   set up, with a few months of history
///     -demo broken     a database that can't be opened
///     -demo-premium    as someone who has Premium
///     -demo-dark       in dark mode, which the simulator is slow to switch to
///     -demo-toasts-stay  messages stay until dismissed, as they do for VoiceOver, so a
///                      busy simulator can't lose an Undo before the test reaches it
struct DemoMode {
    enum Scenario: String { case empty, trackers, broken }

    let scenario: Scenario
    let isPremium: Bool
    let isDark: Bool
    let toastsStay: Bool

    static let current = DemoMode(arguments: ProcessInfo.processInfo.arguments)

    init?(arguments: [String]) {
        guard let flag = arguments.firstIndex(of: "-demo"), arguments.indices.contains(flag + 1),
              let scenario = Scenario(rawValue: arguments[flag + 1]) else { return nil }
        self.scenario = scenario
        isPremium = arguments.contains("-demo-premium")
        isDark = arguments.contains("-demo-dark")
        toastsStay = arguments.contains("-demo-toasts-stay")
    }

    struct Unreadable: Error {}

    @MainActor
    func makeContainer() throws -> ModelContainer {
        if scenario == .broken { throw Unreadable() }
        let defaults = UserDefaults.standard
        defaults.set(scenario == .trackers, forKey: "onboardingCompleted")
        defaults.set(true, forKey: "widgetPromptDismissed")
        defaults.removeObject(forKey: HomeViewModel.sortKey)
        defaults.removeObject(forKey: HomeViewModel.filterKey)
        // The system's question would cover whatever is being tested.
        NotificationService.shared.markOffered()

        let container = try LocalStore.makeInMemoryContainer()
        if scenario == .trackers { try fill(container.mainContext) }
        return container
    }

    // MARK: - Data

    private struct Sample {
        let name: String
        let icon: String
        let category: Int
        let every: Int?
        /// Days ago, newest first.
        let logs: [Int]
        var note: String?
    }

    /// The first five fit the free plan.
    private static let samples = [
        Sample(name: "Oil Change", icon: "oilcan.fill", category: 2, every: 180, logs: [195, 371, 560, 736],
               note: "5W-30, 48,200 miles. Next filter is in the garage."),
        Sample(name: "HVAC Filter", icon: "wind", category: 0, every: 90, logs: [78, 171, 258, 362, 447, 541, 628],
               note: "20x25x1, bought a pack of four"),
        Sample(name: "Haircut", icon: "scissors", category: 3, every: 42, logs: [9, 50, 95, 133, 178, 214, 259]),
        Sample(name: "Call Parents", icon: "phone.fill", category: 4, every: 7, logs: [7, 13, 21, 27, 34, 45, 51]),
        Sample(name: "Dental Cleaning", icon: "cross.case.fill", category: 1, every: 180, logs: [62, 251, 433]),
        Sample(name: "Heartworm Medication", icon: "pills.fill", category: 5, every: 30, logs: [33, 62, 93, 122]),
        Sample(name: "Smoke Detector Batteries", icon: "sensor.fill", category: 0, every: 365, logs: [140]),
        Sample(name: "Board Game Night", icon: "party.popper.fill", category: 4, every: nil, logs: [17, 45]),
        Sample(name: "Eye Exam", icon: "eye.fill", category: 1, every: 730, logs: []),
    ]

    @MainActor
    private func fill(_ context: ModelContext) throws {
        try DataSeeder.seedDefaultCategoriesIfNeeded(modelContext: context)
        let categories = try context.fetch(TrackerStore.liveCategories())
        // Two minutes back, so nothing reads "in 0 seconds".
        let now = Date().addingTimeInterval(-120)
        for sample in Self.samples.prefix(isPremium ? Self.samples.count : FreeTierLimits.maxTrackers) {
            let item = try TrackerStore.createTrackers(
                [.init(
                    name: sample.name, categoryId: categories[sample.category].id,
                    reminderIntervalDays: sample.every, iconName: sample.icon
                )],
                isPremium: true, in: context
            )[0]
            for (index, days) in sample.logs.enumerated() {
                TrackerStore.logCompletion(
                    for: item, at: now.addingTimeInterval(-Double(days) * 86_400),
                    notes: index == 0 ? sample.note : nil, in: context
                )
            }
        }
        try context.save()
    }
}

/// Stands in for the App Store: the products of LastLogged.storekit, and no payment.
struct DemoPurchases: PurchasesClient {
    let isPremium: Bool
    let tierUpdates = AsyncStream<SubscriptionTier> { _ in }

    func configure() {}
    func identifiedUser() async -> String? { nil }
    func currentTier() async throws -> SubscriptionTier { isPremium ? .premium : .free }
    func currentStore() async throws -> SubscriptionStore? { nil }
    func logIn(_ appUserId: String) async throws -> SubscriptionTier { try await currentTier() }
    func logOut() async throws -> SubscriptionTier { try await currentTier() }
    func restore() async throws -> SubscriptionTier { try await currentTier() }
    func purchase(_ plan: Plan) async throws -> PurchaseOutcome { .cancelled }

    func offers() async throws -> [PlanOffer] {
        let year = BillingPeriod(value: 1, unit: .year), month = BillingPeriod(value: 1, unit: .month)
        return [
            PlanOffer(plan: .annual, price: 24.99, priceText: "$24.99", currencyCode: "USD", period: year, intro: nil),
            PlanOffer(plan: .monthly, price: 3.99, priceText: "$3.99", currencyCode: "USD", period: month, intro: nil),
            PlanOffer(plan: .lifetime, price: 59.99, priceText: "$59.99", currencyCode: "USD", period: nil, intro: nil),
        ]
    }
}
#endif
