import Foundation
import TelemetryDeck

/// Anonymous usage counts. Off means nothing is sent and the SDK isn't running.
/// A build without a TelemetryDeck app ID never starts it at all.
@MainActor
@Observable
final class AnalyticsService {
    static let shared = AnalyticsService(
        defaults: .standard, sender: TelemetryDeckSender(), isConfigured: AppSecrets.isAnalyticsConfigured
    )

    private static let optOutKey = "analyticsOptedOut"

    var isEnabled: Bool {
        didSet {
            guard isEnabled != oldValue else { return }
            defaults.set(!isEnabled, forKey: Self.optOutKey)
            guard isConfigured else { return }
            if isEnabled { sender.start() } else { sender.stop() }
        }
    }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let sender: any AnalyticsSender
    /// False when the build has no app ID: the switch still works, nothing runs.
    @ObservationIgnored let isConfigured: Bool

    init(defaults: UserDefaults, sender: any AnalyticsSender, isConfigured: Bool = true) {
        self.defaults = defaults
        self.sender = sender
        self.isConfigured = isConfigured
        isEnabled = !defaults.bool(forKey: Self.optOutKey)
    }

    func configure() {
        if isConfigured, isEnabled { sender.start() }
    }

    private func signal(_ name: String, _ parameters: [String: String] = [:]) {
        guard isConfigured, isEnabled else { return }
        sender.send(name, parameters)
    }

    // MARK: - Events

    func trackItemCreated() {
        signal("item_created")
    }

    func trackItemLogged() {
        signal("item_logged")
    }

    func trackOnboardingCompleted() {
        signal("onboarding_completed")
    }

    func trackPaywallPresented() {
        signal("paywall_presented")
    }

    func trackPaywallDismissed() {
        signal("paywall_dismissed")
    }

    func trackPaywallConverted() {
        signal("paywall_converted")
    }

    func trackTrialStarted() {
        signal("trial_started")
    }

    func trackStarterPicked() {
        signal("starter_picked")
    }

    func trackAccountDeleted() {
        signal("account_deleted")
    }

    func trackEvent(_ name: String) {
        signal(name)
    }

    // MARK: - Error Tracking

    /// Every error the app handles comes through here. Crash reports have nothing to do
    /// with the usage statistics switch, so Sentry hears about it either way.
    func trackError(_ context: String, error: any Error) {
        CrashReportingService.capture(error, context: context)
        signal("app_error", Self.parameters(context: context, error: error))
    }

    /// Domain and code only. A description can hold a file path, an email address or
    /// a tracker's name.
    nonisolated static func parameters(context: String, error: any Error) -> [String: String] {
        let error = error as NSError
        return ["context": context, "domain": error.domain, "code": String(error.code)]
    }
}

@MainActor
protocol AnalyticsSender {
    func start()
    func stop()
    func send(_ name: String, _ parameters: [String: String])
}

struct TelemetryDeckSender: AnalyticsSender {
    func start() {
        TelemetryDeck.initialize(config: TelemetryDeck.Config(appID: AppSecrets.telemetryDeckAppID))
    }

    func stop() {
        TelemetryDeck.terminate()
    }

    func send(_ name: String, _ parameters: [String: String]) {
        TelemetryDeck.signal(name, parameters: parameters)
    }
}
