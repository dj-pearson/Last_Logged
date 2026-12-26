import Foundation

// ============================================================
// IMPORTANT: Secrets are injected via xcconfig, never hardcoded.
//
// Layout:
//   LastLogged/Config/Debug.xcconfig   — wired to Debug builds
//   LastLogged/Config/Release.xcconfig — wired to Release builds
//   LastLogged/Config/Secrets.xcconfig — gitignored; real keys here
//   LastLogged/Config/Secrets.example.xcconfig — committed placeholder
//
// Info.plist declares $(SUPABASE_URL), $(SUPABASE_ANON_KEY),
// $(EDGE_FUNCTIONS_URL), $(REVENUECAT_API_KEY), $(TELEMETRYDECK_APP_ID) and
// $(SENTRY_DSN). Those values are substituted at build time and read here via
// Bundle.main.
//
// validate() prints the problems in DEBUG and fatalErrors in RELEASE — a
// safety net that keeps a build with placeholder keys, a URL that lost its
// host to the xcconfig '//' comment, or no account-deletion server out of
// the App Store.
// ============================================================

/// The values one build was given. The app reads `.bundle`; tests build their own.
struct AppConfiguration: Sendable {
    var supabaseURL = ""
    var supabaseAnonKey = ""
    var revenueCatAPIKey = ""
    /// Optional. Analytics is off when blank.
    var telemetryDeckAppID = ""
    /// Optional. Crash reporting is off when blank.
    var sentryDSN = ""
    /// Account deletion, export and the sign-in rate limit. Required for release:
    /// Apple rejects an app whose accounts can't be deleted.
    var edgeFunctionsURL = ""

    static let bundle = AppConfiguration(
        supabaseURL: infoValue("SUPABASE_URL"),
        supabaseAnonKey: infoValue("SUPABASE_ANON_KEY"),
        revenueCatAPIKey: infoValue("REVENUECAT_API_KEY"),
        telemetryDeckAppID: infoValue("TELEMETRYDECK_APP_ID"),
        sentryDSN: infoValue("SENTRY_DSN"),
        edgeFunctionsURL: infoValue("EDGE_FUNCTIONS_URL")
    )

    private static func infoValue(_ key: String) -> String {
        (Bundle.main.object(forInfoDictionaryKey: key) as? String) ?? ""
    }

    var isAnalyticsConfigured: Bool { !AppSecrets.isPlaceholder(telemetryDeckAppID) }

    var isCrashReportingConfigured: Bool { !AppSecrets.isPlaceholder(sentryDSN) }

    /// Everything that stops this build working as shipped. Empty means it's fine
    /// to release. Optional services only count when they are set but unusable.
    var problems: [String] {
        var problems: [String] = []
        if AppSecrets.serviceURL(supabaseURL) == nil {
            problems.append("SUPABASE_URL is not an https address with a host (got \"\(supabaseURL)\").")
        }
        for (key, value) in [("SUPABASE_ANON_KEY", supabaseAnonKey), ("REVENUECAT_API_KEY", revenueCatAPIKey)]
        where AppSecrets.isPlaceholder(value) {
            problems.append("\(key) is still a placeholder.")
        }
        if AppSecrets.serviceURL(edgeFunctionsURL) == nil {
            problems.append("EDGE_FUNCTIONS_URL is not set. Delete Account will be unavailable.")
        }
        if isCrashReportingConfigured, AppSecrets.serviceURL(sentryDSN) == nil {
            problems.append("SENTRY_DSN is set but has no host (got \"\(sentryDSN)\").")
        }
        return problems
    }
}

enum AppSecrets {
    static var supabaseURL: String { AppConfiguration.bundle.supabaseURL }
    static var supabaseAnonKey: String { AppConfiguration.bundle.supabaseAnonKey }
    static var revenueCatAPIKey: String { AppConfiguration.bundle.revenueCatAPIKey }
    static var telemetryDeckAppID: String { AppConfiguration.bundle.telemetryDeckAppID }

    /// Optional. Crash reporting is disabled entirely when this is blank, so a
    /// local or CI build needs no Sentry project.
    static var sentryDSN: String { AppConfiguration.bundle.sentryDSN }

    /// Host of the edge service: account deletion, export and the sign-in rate
    /// limit. nil when blank, and those features say they aren't available, which
    /// only a Debug build may reach: `validate()` stops a Release build without it.
    static let edgeFunctionsURL: URL? = serviceURL(AppConfiguration.bundle.edgeFunctionsURL)

    static func serviceURL(_ value: String) -> URL? {
        guard !isPlaceholder(value), let url = URL(string: value), url.scheme == "https",
              let host = url.host, !host.isEmpty else {
            return nil
        }
        return url
    }

    static func isPlaceholder(_ value: String) -> Bool {
        value.isEmpty || value.contains("YOUR_") || value.contains("your-")
    }

    static var isAnalyticsConfigured: Bool { AppConfiguration.bundle.isAnalyticsConfigured }

    static var isCrashReportingConfigured: Bool { AppConfiguration.bundle.isCrashReportingConfigured }

    static func validate(_ configuration: AppConfiguration = .bundle) {
        for problem in configuration.problems {
            #if DEBUG
            print("⚠️ [AppSecrets] \(problem) Fill in Config/Secrets.xcconfig.")
            #else
            fatalError("[AppSecrets] \(problem) Configure real values before building for release.")
            #endif
        }
    }
}
