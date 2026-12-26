import UIKit
import UserNotifications
import WidgetKit

/// What the app leaves around the system besides its database. All of it can name
/// a user's trackers, so all of it goes when their account leaves this device.
@MainActor
protocol DeviceTraces: AnyObject {
    /// The APNs token this device last received.
    var pushToken: String? { get set }
    var deviceName: String { get }
    func requestPushToken() async
    /// Clears reminders, delivered notifications, Live Activities and widget
    /// content, and stops remote notifications even if the server can't be told.
    func clear()
    func reloadWidgets()
}

final class SystemDeviceTraces: DeviceTraces {
    private static let pushTokenKey = "apnsDeviceToken"

    var pushToken: String? {
        get { UserDefaults.standard.string(forKey: Self.pushTokenKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.pushTokenKey) }
    }

    var deviceName: String { UIDevice.current.name }

    func requestPushToken() async {
        await AppDelegate.registerForPushIfAuthorized()
    }

    func clear() {
        let center = UNUserNotificationCenter.current()
        center.removeAllPendingNotificationRequests()
        center.removeAllDeliveredNotifications()
        UIApplication.shared.unregisterForRemoteNotifications()
        Task { await LiveActivityManager.shared.endAll() }
        Backup.removeFiles()
        reloadWidgets()
    }

    func reloadWidgets() {
        WidgetCenter.shared.reloadAllTimelines()
        // Siri knows only the tracker names it was last told.
        LastLoggedShortcuts.updateAppShortcutParameters()
    }
}
