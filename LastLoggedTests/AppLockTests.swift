import XCTest
@testable import LastLogged

@MainActor
private final class FakeAuthenticator: DeviceAuthenticator {
    var method = UnlockMethod.passcode
    var succeeds = true
    private(set) var asked = 0

    func authenticate(reason: String) async -> Bool {
        asked += 1
        return succeeds
    }
}

@MainActor
final class AppLockTests: XCTestCase {
    private let authenticator = FakeAuthenticator()
    private let defaults = UserDefaults(suiteName: "lock-\(UUID().uuidString)")!

    private func lock() -> BiometricService { BiometricService(authenticator: authenticator, defaults: defaults) }

    // MARK: - What covers the app

    func testCovers() {
        var state = AppLockState(isEnabled: false)
        XCTAssertEqual(state.cover(isActive: false), .none)

        state.isEnabled = true
        XCTAssertEqual(state.cover(isActive: true), .none)
        XCTAssertEqual(state.cover(isActive: false), .shield, "the app switcher takes its picture now")
        state.didEnterBackground()
        XCTAssertEqual(state.cover(isActive: false), .locked)
        XCTAssertEqual(state.cover(isActive: true), .locked)
        state.unlock()
        XCTAssertEqual(state.cover(isActive: true), .none)
    }

    func testAnEnabledLockIsLockedFromTheStart() {
        defaults.set(true, forKey: "biometricLockEnabled")
        XCTAssertEqual(lock().state.cover(isActive: true), .locked)
    }

    // MARK: - Unlocking

    func testCancellingDoesNotBringTheQuestionStraightBack() async {
        defaults.set(true, forKey: "biometricLockEnabled")
        let lock = lock()
        authenticator.succeeds = false
        await lock.didBecomeActive()
        // iOS reactivates the app when its Face ID panel closes.
        await lock.didBecomeActive()
        XCTAssertEqual(authenticator.asked, 1)
        XCTAssertEqual(lock.state.cover(isActive: true), .locked)

        lock.didEnterBackground()
        authenticator.succeeds = true
        await lock.didBecomeActive()
        XCTAssertEqual(authenticator.asked, 2)
        XCTAssertEqual(lock.state.cover(isActive: true), .none)
    }

    func testRemovingThePasscodeDoesNotShutTheOwnerOut() async {
        defaults.set(true, forKey: "biometricLockEnabled")
        authenticator.method = .none
        let lock = lock()
        await lock.unlock()
        XCTAssertEqual(lock.state.cover(isActive: true), .none)
        XCTAssertEqual(authenticator.asked, 0)
    }

    // MARK: - The setting

    func testAPasscodeAloneIsEnoughToTurnItOn() async {
        let lock = lock()
        await lock.setEnabled(true)
        XCTAssertTrue(lock.isEnabled)
        XCTAssertTrue(defaults.bool(forKey: "biometricLockEnabled"))
        XCTAssertEqual(lock.state.cover(isActive: true), .none)
    }

    func testTurningItOffNeedsTheSameCheck() async {
        let lock = lock()
        await lock.setEnabled(true)
        authenticator.succeeds = false
        await lock.setEnabled(false)
        XCTAssertTrue(lock.isEnabled)
        authenticator.succeeds = true
        await lock.setEnabled(false)
        XCTAssertFalse(lock.isEnabled)
        XCTAssertEqual(authenticator.asked, 3)
    }

    func testWithoutAPasscodeItCannotBeTurnedOn() async {
        authenticator.method = .none
        let lock = lock()
        await lock.setEnabled(true)
        XCTAssertFalse(lock.isEnabled)
    }
}

@MainActor
private final class FakeSender: AnalyticsSender {
    private(set) var isRunning = false
    private(set) var sent: [String] = []
    func start() { isRunning = true }
    func stop() { isRunning = false }
    func send(_ name: String, _ parameters: [String: String]) { sent.append(name) }
}

@MainActor
final class AnalyticsTests: XCTestCase {
    func testErrorsAreReportedWithoutTheirText() {
        struct Leaky: LocalizedError { var errorDescription: String? { "Mum's insulin, me@example.com" } }
        let sent = AnalyticsService.parameters(context: "save", error: Leaky())
        XCTAssertEqual(Set(sent.keys), ["context", "domain", "code"])
        XCTAssertFalse(sent.values.contains { $0.contains("insulin") || $0.contains("@") })

        let file = NSError(domain: NSCocoaErrorDomain, code: 4, userInfo: [NSFilePathErrorKey: "/Users/someone"])
        XCTAssertEqual(
            AnalyticsService.parameters(context: "save", error: file),
            ["context": "save", "domain": NSCocoaErrorDomain, "code": "4"]
        )
    }

    func testOptingOutStopsEverythingAndIsRemembered() {
        let defaults = UserDefaults(suiteName: "analytics-\(UUID().uuidString)")!
        let sender = FakeSender()
        let analytics = AnalyticsService(defaults: defaults, sender: sender)
        analytics.configure()
        analytics.trackItemLogged()
        XCTAssertEqual(sender.sent, ["item_logged"])

        analytics.isEnabled = false
        XCTAssertFalse(sender.isRunning)
        analytics.trackItemLogged()
        analytics.trackError("save", error: URLError(.timedOut))
        XCTAssertEqual(sender.sent, ["item_logged"])

        let next = FakeSender()
        let relaunched = AnalyticsService(defaults: defaults, sender: next)
        relaunched.configure()
        XCTAssertFalse(relaunched.isEnabled)
        XCTAssertFalse(next.isRunning)
        relaunched.isEnabled = true
        XCTAssertTrue(next.isRunning)
    }
}
