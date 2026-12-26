import Foundation
import Sentry

/// Crash and unhandled-error reporting.
///
/// Before this existed, a crash in production was invisible until a user left a
/// review. Everything here is gated on a DSN being configured, so local and CI
/// builds send nothing and need no Sentry project.
///
/// Privacy: tracker names, notes, emails, and auth tokens are user content and
/// must never reach a third party. `beforeSend` scrubs the payload and
/// `sendDefaultPii` is off — the store-listing privacy answers depend on that
/// staying true.
enum CrashReportingService {

    static func configure() {
        guard AppSecrets.isCrashReportingConfigured else {
            #if DEBUG
            print("[CrashReporting] No SENTRY_DSN configured. Crash reporting is off.")
            #endif
            return
        }

        SentrySDK.start { options in
            options.dsn = AppSecrets.sentryDSN
            // Without these, a crash can't be told from one that was fixed two versions ago.
            let release = Release(info: Bundle.main.infoDictionary ?? [:])
            options.releaseName = release.name
            options.dist = release.build

            #if DEBUG
            options.environment = "debug"
            // Full sampling in debug; production is sampled to keep the quota
            // meaningful on a consumer app.
            options.tracesSampleRate = 1.0
            #else
            options.environment = "production"
            options.tracesSampleRate = 0.2
            #endif

            keepPrivate(options)
        }
    }

    /// What Sentry may collect. Separate so a test can check it.
    static func keepPrivate(_ options: Options) {
        // Never attach IP addresses, usernames, or emails.
        options.sendDefaultPii = false

        // Screenshots and view hierarchies would capture a user's entire
        // tracker list — exactly the content we promise not to collect.
        options.attachScreenshot = false
        options.attachViewHierarchy = false

        // Request spans and failed-request events carry the URL, and sync's URLs
        // name the account (`auth_id=eq...`) and the rows asked for.
        options.enableNetworkTracking = false
        options.enableCaptureFailedRequests = false
        options.enableNetworkBreadcrumbs = false

        options.beforeSend = { event in
            scrub(event)
        }

        options.beforeBreadcrumb = { crumb in
            // Breadcrumb messages can contain view titles built from tracker
            // names, so drop the message and keep only the category.
            crumb.message = nil
            crumb.data = nil
            return crumb
        }
    }

    /// Removes user content from an event before it leaves the device.
    private static func scrub(_ event: Event) -> Event? {
        event.user = nil
        event.serverName = nil

        // `extra` is where ad-hoc context accumulates; the safest policy for a
        // personal-data app is to drop it wholesale.
        event.extra = nil

        return event
    }

    /// Reports a handled error. Call `AnalyticsService.trackError` instead, which does
    /// both. Only the domain and code go out: a description can hold a tracker's name.
    static func capture(_ error: any Error, context: String) {
        guard AppSecrets.isCrashReportingConfigured else { return }
        let error = error as NSError
        SentrySDK.capture(error: NSError(domain: error.domain, code: error.code)) { scope in
            // A short, developer-authored label, never user content.
            scope.setTag(value: context, key: "context")
        }
    }

    /// Named the way Sentry matches uploaded symbols: bundle@version+build.
    struct Release: Equatable {
        let name: String
        let build: String

        init(info: [String: Any]) {
            let bundle = info["CFBundleIdentifier"] as? String ?? "com.pearsonmedia.lastlogged"
            let version = info["CFBundleShortVersionString"] as? String ?? "0"
            build = info["CFBundleVersion"] as? String ?? "0"
            name = "\(bundle)@\(version)+\(build)"
        }
    }
}
