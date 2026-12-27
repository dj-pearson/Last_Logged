import SwiftData
import SwiftUI
import WidgetKit
import XCTest
@testable import LastLogged

/// Puts the main screens in a real window, in both appearances and at the largest
/// text size. CI keeps the pictures, so a change can be looked at without a Mac.
@MainActor
final class ScreenTests: XCTestCase {
    private var phone: Phone!
    /// The windows drawn so far, held weakly to see when UIKit has let them go.
    private var windows: [WeakWindow] = []

    override func setUp() async throws {
        phone = try Phone(FakeDatabase())
        try fill()
    }

    override func tearDown() async throws {
        // Let the last screen go before its database does. UIKit sometimes holds on to a
        // hidden window for a while; that is no failure of the screen, so don't wait forever.
        _ = await eventually(timeout: .seconds(3)) { self.windows.allSatisfy { $0.window == nil } }
        windows = []
        phone = nil
    }

    private func fill() throws {
        let categories = try phone.categories()
        func add(_ name: String, _ icon: String, category: UUID, every days: Int?, daysAgo: [Int]) throws {
            let item = try TrackerStore.createTrackers(
                [.init(name: name, categoryId: category, reminderIntervalDays: days, iconName: icon)],
                isPremium: true, in: phone.context
            )[0]
            for day in daysAgo {
                TrackerStore.logCompletion(
                    for: item, at: Date().addingTimeInterval(-Double(day) * 86_400), in: phone.context
                )
            }
        }
        try add("Oil Change", "oilcan.fill", category: categories[2].id, every: 90, daysAgo: Array(stride(from: 100, to: 1400, by: 100)))
        try add("Haircut", "scissors", category: categories[3].id, every: 42, daysAgo: [3])
        try add("Call Parents", "phone.fill", category: UUID(), every: 14, daysAgo: [])
        try phone.context.save()
    }

    private func show(_ name: String, _ view: some View, largeText: Bool = true) async throws {
        try await capture(name, view)
        try await capture("\(name)-dark", view, dark: true)
        if largeText { try await capture("\(name)-large", view, size: .accessibility5) }
    }

    private func capture(
        _ name: String, _ view: some View, dark: Bool = false, size: DynamicTypeSize = .large
    ) async throws {
        let scene = try await windowScene()
        let window = UIWindow(windowScene: scene)
        window.overrideUserInterfaceStyle = dark ? .dark : .light
        window.rootViewController = UIHostingController(
            rootView: view.dynamicTypeSize(size).modelContainer(phone.container)
        )
        window.windowLevel = .alert + 2
        window.isHidden = false
        windows.append(WeakWindow(window: window))
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }

        let data = await settledPicture(of: window)
        XCTAssertGreaterThan(data.count, 10_000, "\(name) looks empty")
        if let directory = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"] {
            try data.write(to: URL(filePath: directory).appending(path: "\(name).png"))
        }
    }

    // MARK: - Screens

    func testOnboarding() async throws {
        for page in 0...2 {
            let viewModel = OnboardingViewModel(
                modelContext: phone.context, defaults: UserDefaults(suiteName: "screens")!, isPremium: { false }
            )
            viewModel.groups.flatMap(\.starters).prefix(2).forEach(viewModel.toggle)
            viewModel.currentPage = page
            try await show("onboarding-\(page + 1)", OnboardingView(viewModel: viewModel))
        }
    }

    func testHome() async throws {
        let home = HomeViewModel(modelContext: phone.context, defaults: UserDefaults(suiteName: "screens")!)
        home.sort = .mostOverdue
        home.filter = .all
        try await show("home", HomeView(viewModel: home))
        home.sort = .manual
        try await show("home-by-category", HomeView(viewModel: home), largeText: false)
        home.query = "zzz"
        try await show("home-no-results", HomeView(viewModel: home), largeText: false)
    }

    func testArchiveAndCategories() async throws {
        let item = try XCTUnwrap(phone.trackers().first)
        TrackerStore.archive(item)
        try phone.context.save()
        try await show("archive", NavigationStack { ArchiveView() })
        try await show("categories", NavigationStack { CategoriesView() })
        try await show("category", CategoryFormView(viewModel: CategoriesViewModel(modelContext: phone.context), category: nil))
        try await show("icons", IconPickerView(selectedIcon: .constant("car.fill")), largeText: false)
    }

    /// At their real sizes on a 6.1 inch iPhone, on a gray stand-in for the wallpaper.
    func testWidgets() async throws {
        func widget(
            _ content: LastLoggedWidgetEntry.Content, _ family: WidgetFamily, _ width: CGFloat, _ height: CGFloat,
            badge: Bool = false
        ) -> some View {
            let isOnHomeScreen = [.systemSmall, .systemMedium, .systemLarge].contains(family)
            let entry = LastLoggedWidgetEntry(date: Date(), content: content, showsPremiumBadge: badge)
            return LastLoggedWidgetEntryView(entry: entry, testFamily: family)
                .padding(isOnHomeScreen ? 16 : 0)
                .frame(width: width, height: height)
                .background(isOnHomeScreen ? AnyShapeStyle(.background) : AnyShapeStyle(.clear))
                .clipShape(RoundedRectangle(cornerRadius: isOnHomeScreen ? 22 : 0))
        }
        let items = LastLoggedWidgetEntry.Content.items(OverdueItem.sampleItems)
        try await show("widgets", VStack(spacing: 12) {
            HStack(spacing: 12) {
                widget(items, .systemSmall, 158, 158)
                widget(.premiumOnly, .systemSmall, 158, 158)
            }
            widget(items, .systemMedium, 338, 158)
            widget(items, .systemLarge, 338, 354)
            HStack(spacing: 20) {
                widget(items, .accessoryCircular, 72, 72)
                widget(items, .accessoryRectangular, 160, 72)
            }
            widget(items, .accessoryInline, 260, 26)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.gray.opacity(0.35)))

        // What a free user sees in the gallery, and the store's error states.
        try await show("widgets-gallery", VStack(spacing: 12) {
            widget(items, .systemMedium, 338, 158, badge: true)
            widget(items, .systemLarge, 338, 354, badge: true)
            HStack(spacing: 12) {
                widget(.needsApp, .systemSmall, 158, 158)
                widget(.unavailable, .systemSmall, 158, 158)
            }
            HStack(spacing: 20) {
                widget(items, .accessoryCircular, 72, 72, badge: true)
                widget(items, .accessoryRectangular, 160, 72, badge: true)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.gray.opacity(0.35)))
    }

    func testRecovery() async throws {
        struct Broken: Error {}
        let store = AppStore(url: nil, open: { throw Broken() }, onOpen: { _ in })
        try await show("recovery", RecoveryView(store: store))
    }

    func testDetail() async throws {
        let item = try XCTUnwrap(phone.trackers().first { $0.name == "Oil Change" })
        try await show("detail", NavigationStack { TrackerDetailView(item: item) })
    }

    func testForms() async throws {
        let home = HomeViewModel(modelContext: phone.context, isPremium: { false })
        try await show("new-tracker", AddTrackerView(viewModel: home))
        let item = try XCTUnwrap(phone.trackers().first)
        try await show("log-with-date", QuickLogSheet(item: item) { _, _ in true })
        try await show("templates", TemplatePickerView(viewModel: home))
    }

    func testSettingsAndAccount() async throws {
        try await show("settings", SettingsView())
        try await show("account", AuthView())
        let signUp = AuthViewModel()
        signUp.showingEmailForm = true
        signUp.isSignUp = true
        signUp.email = "someone@example"
        signUp.password = "short"
        signUp.errorMessage = AuthViewModel.sanitizeAuthError(URLError(.notConnectedToInternet))
        try await show("account-sign-up", AuthView(viewModel: signUp))
        try await show("reminder-offer", ReminderOfferView())
        try await show("licenses", NavigationStack { AcknowledgementsView() })
    }

    func testPaywall() async throws {
        let client = FakePurchases()
        let year = BillingPeriod(value: 1, unit: .year), month = BillingPeriod(value: 1, unit: .month)
        let trial = IntroOffer(
            kind: .freeTrial, priceText: "$0.00", period: BillingPeriod(value: 1, unit: .week), periodCount: 1
        )
        client.available = [
            PlanOffer(plan: .annual, price: 24.99, priceText: "$24.99", currencyCode: "USD", period: year, intro: trial),
            PlanOffer(plan: .monthly, price: 3.99, priceText: "$3.99", currencyCode: "USD", period: month, intro: trial),
            PlanOffer(plan: .lifetime, price: 59.99, priceText: "$59.99", currencyCode: "USD", period: nil, intro: nil),
        ]
        func model() -> PaywallModel {
            PaywallModel(purchases: RevenueCatService(client: client, cache: CacheBox().cache))
        }
        try await show("paywall", PaywallView(model: model()))
        client.failure = .offline
        try await show("paywall-offline", PaywallView(model: model()), largeText: false)
        client.failure = nil
        client.outcome = .pending
        let pending = model()
        await pending.load()
        await pending.buy()
        try await show("paywall-pending", PaywallView(model: pending), largeText: false)
    }

    /// Sheets and alerts are above anything drawn inside the app's own window.
    func testTheLockIsAWindowAboveEverything() async throws {
        let scene = try await windowScene()
        let defaults = UserDefaults(suiteName: "screens-lock")!
        defaults.set(true, forKey: "biometricLockEnabled")
        let lock = BiometricService(authenticator: DenyingAuthenticator(), defaults: defaults)
        let windows = AppLockWindows(lock: lock)
        windows.start()
        lock.didEnterBackground()

        let cover = try XCTUnwrap(scene.windows.filter { !$0.isHidden }.max { $0.windowLevel < $1.windowLevel })
        XCTAssertGreaterThan(cover.windowLevel, .alert)
        XCTAssertTrue(cover.accessibilityViewIsModal)
        XCTAssertEqual(cover.bounds.size, scene.screen.bounds.size)
        let data = await settledPicture(of: cover)
        if let directory = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"] {
            try data.write(to: URL(filePath: directory).appending(path: "locked.png"))
        }

        // Leave nothing over the other tests.
        defaults.removeObject(forKey: "biometricLockEnabled")
        cover.isHidden = true
        withExtendedLifetime(windows) {}
    }
}

/// The test host's scene. On a simulator that has only just booted it can connect after
/// the tests have started, or not at all until one is asked for.
@MainActor
private func windowScene() async throws -> UIWindowScene {
    func first() -> UIWindowScene? { UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first }
    let connected = await eventually(timeout: .seconds(15)) { first() != nil }
    if !connected {
        UIApplication.shared.activateSceneSession(for: UISceneSessionActivationRequest(role: .windowApplication))
        _ = await eventually(timeout: .seconds(30)) { first() != nil }
    }
    return try XCTUnwrap(first(), "the test host has no window scene")
}

/// Draws the window until three pictures in a row match, so that layout, `.task` loads
/// and transitions are done. A spinner never stops, so after `timeout` the last one is it.
@MainActor
private func settledPicture(of window: UIWindow, timeout: Duration = .seconds(10)) async -> Data {
    let renderer = UIGraphicsImageRenderer(bounds: window.bounds)
    func draw() -> Data {
        renderer.image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }.pngData() ?? Data()
    }
    var last = draw(), matches = 0
    _ = await eventually(timeout: timeout) {
        let next = draw()
        matches = next == last ? matches + 1 : 0
        last = next
        return matches >= 2
    }
    return last
}

private struct WeakWindow {
    weak var window: UIWindow?
}

private struct DenyingAuthenticator: DeviceAuthenticator {
    let method = UnlockMethod.faceID
    func authenticate(reason: String) async -> Bool { false }
}
