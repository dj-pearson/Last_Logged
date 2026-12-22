import UIKit
import UserNotifications

/// Hosts the UIKit-only callbacks SwiftUI's `App` lifecycle does not expose.
///
/// The reminder digest sent by `edge-functions/src/reminder-digest.ts` is
/// addressed to rows in Supabase's `user_devices` table. Without APNs
/// registration the app never contributes a row, so digests have nowhere to go —
/// this delegate is what puts an iOS token in that table.
final class AppDelegate: NSObject, UIApplicationDelegate {
    private let lockWindows = AppLockWindows(lock: .shared)

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        SystemReminderCenter().registerActions()
        lockWindows.start()
        return true
    }

    // MARK: - Remote Notification Registration

    /// Registers for APNs, but only once the user has actually granted
    /// notification permission — registering earlier would prompt nothing and
    /// produce a token for a user who has opted out.
    ///
    /// Safe to call on every launch: APNs tokens rotate (OS upgrade, restore
    /// from backup, app reinstall), and re-registering is how a stale token in
    /// `user_devices` gets replaced.
    static func registerForPushIfAuthorized() async {
        // Pushes are per account. Registering after a sign-out could bring back
        // the previous user's digests if the server never heard about it.
        guard SupabaseService.shared.isSignedIn else { return }
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        guard settings.authorizationStatus == .authorized
                || settings.authorizationStatus == .provisional else {
            return
        }
        UIApplication.shared.registerForRemoteNotifications()
    }

    func application(
        _ application: UIApplication,
        didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
    ) {
        let token = deviceToken.map { String(format: "%02.2hhx", $0) }.joined()

        Task {
            await SupabaseService.shared.registerDeviceToken(token)
        }
    }

    func application(
        _ application: UIApplication,
        didFailToRegisterForRemoteNotificationsWithError error: Error
    ) {
        // Expected on the Simulator and when the device is offline. Never fatal:
        // local notifications keep working, the user just misses server digests.
        AnalyticsService.shared.trackError("apns_registration_failed", error: error)
    }
}

// MARK: - UNUserNotificationCenterDelegate

extension AppDelegate: UNUserNotificationCenterDelegate {

    /// Without this, a reminder that fires while the app is open is swallowed
    /// silently — the user sees nothing and assumes reminders are broken.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    /// Handles a tap on a reminder or on one of its buttons.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        // Take what is needed off the response here: it isn't Sendable, and iOS
        // calls this on a background thread.
        guard let rawId = response.notification.request.content.userInfo[SystemReminderCenter.trackerKey] as? String,
              let trackerId = UUID(uuidString: rawId) else { return }
        await handleReminder(action: response.actionIdentifier, trackerId: trackerId)
    }

    @MainActor
    private func handleReminder(action: String, trackerId: UUID) async {
        switch action {
        case SystemReminderCenter.logAction:
            guard let context = SupabaseService.shared.mainContext else { return }
            await NotificationService.shared.logFromReminder(trackerId: trackerId, in: context)

        case SystemReminderCenter.snoozeAction:
            await NotificationService.shared.snoozeUntilTomorrow(trackerId: trackerId)

        case UNNotificationDefaultActionIdentifier:
            // A plain tap opens the tracker, reusing the deep-link path so
            // there is one place that decides where a tracker id navigates.
            DeepLinkRouter.shared.pendingTarget = .trackerDetail(trackerId)

        default:
            // Dismiss and any future actions need no handling.
            break
        }
    }
}
