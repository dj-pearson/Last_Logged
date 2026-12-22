import Foundation
import SwiftData
import UserNotifications

enum ReminderAccess: Equatable, Sendable {
    /// Not looked up yet.
    case unknown
    case notAsked
    case allowed
    case denied
}

/// iOS's notification center, behind a protocol so scheduling can be tested.
protocol ReminderCenter: Sendable {
    func access() async -> ReminderAccess
    /// Shows the system's question if it hasn't been answered yet.
    func requestAccess() async -> ReminderAccess
    func pendingIds() async -> [String]
    func add(_ reminder: PlannedReminder) async
    func removePending(_ ids: [String])
    /// Reminders on the lock screen and in Notification Center: request id and tracker.
    func delivered() async -> [(id: String, trackerId: UUID)]
    func removeDelivered(_ ids: [String])
}

/// Makes iOS's list of reminders match the trackers. The app and the widget both use
/// it; the widget shares the app's notifications.
enum ReminderScheduler {

    /// Reads the trackers that should remind. Kept apart from `apply` because a model
    /// context can't cross an await.
    static func trackers(in context: ModelContext, preferences: ReminderPreferences) throws -> [ReminderTracker] {
        let muted = preferences.mutedIds
        let snoozes = preferences.snoozes
        return try context.fetch(TrackerStore.activeTrackers()).compactMap { item in
            guard let interval = SyncPolicy.validInterval(item.reminderIntervalDays), !muted.contains(item.id) else {
                return nil
            }
            return ReminderTracker(
                id: item.id, name: item.name, intervalDays: interval,
                lastCompletedAt: item.lastCompletedAt, createdAt: item.createdAt,
                snoozedUntil: snoozes[item.id]
            )
        }
    }

    /// - Returns: how many trackers found no place among the 64.
    @discardableResult
    static func apply(
        _ trackers: [ReminderTracker], isEnabled: Bool, time: ReminderTime,
        to center: any ReminderCenter, now: Date = Date(), calendar: Calendar = .current
    ) async -> Int {
        let isOn = await center.access() == .allowed && isEnabled
        let plan = isOn ? ReminderPlan(trackers: trackers, time: time, now: now, calendar: calendar) : .empty

        // The new ones first. If this is cut short, old reminders are better than none.
        // Unless they don't fit next to the old ones: past 64, iOS drops whichever fires
        // last without a word, and that can be one just added.
        let wanted = Set(plan.reminders.map(\.id))
        let pending = await center.pendingIds()
        let stale = pending.filter { !wanted.contains($0) }
        let makesRoomFirst = wanted.union(pending).count > ReminderPlan.systemLimit
        if makesRoomFirst { center.removePending(stale) }
        for reminder in plan.reminders { await center.add(reminder) }
        if !makesRoomFirst { center.removePending(stale) }

        let asking = Set(
            isOn ? trackers.filter { ReminderPlan.isAsking($0, now: now, calendar: calendar) }.map(\.id) : []
        )
        center.removeDelivered(await center.delivered().filter { !asking.contains($0.trackerId) }.map(\.id))
        return plan.waitingCount
    }
}

enum ReminderText {
    static func body(daysSinceLast: Int?) -> String {
        guard let days = daysSinceLast else { return String(localized: "You haven't logged this yet.") }
        return String(localized: "Last logged \(days) days ago.")
    }
}

struct SystemReminderCenter: ReminderCenter {
    static let category = "TRACKER_REMINDER"
    static let logAction = "LOG_NOW_ACTION"
    static let snoozeAction = "SNOOZE_ACTION"
    static let trackerKey = "trackerItemId"

    private var center: UNUserNotificationCenter { .current() }

    func registerActions() {
        center.setNotificationCategories([UNNotificationCategory(
            identifier: Self.category,
            actions: [
                UNNotificationAction(
                    identifier: Self.logAction, title: String(localized: "Log Now"), options: [.foreground]
                ),
                UNNotificationAction(
                    identifier: Self.snoozeAction, title: String(localized: "Remind Me Tomorrow"), options: []
                ),
            ],
            intentIdentifiers: []
        )])
    }

    func access() async -> ReminderAccess {
        await withCheckedContinuation { continuation in
            center.getNotificationSettings { settings in
                switch settings.authorizationStatus {
                case .notDetermined: continuation.resume(returning: .notAsked)
                case .denied: continuation.resume(returning: .denied)
                default: continuation.resume(returning: .allowed)
                }
            }
        }
    }

    func requestAccess() async -> ReminderAccess {
        _ = try? await center.requestAuthorization(options: [.alert, .sound])
        return await access()
    }

    func pendingIds() async -> [String] {
        await withCheckedContinuation { continuation in
            center.getPendingNotificationRequests { continuation.resume(returning: $0.map(\.identifier)) }
        }
    }

    func add(_ reminder: PlannedReminder) async {
        let content = UNMutableNotificationContent()
        content.title = reminder.name
        content.body = ReminderText.body(daysSinceLast: reminder.daysSinceLast)
        content.sound = .default
        content.categoryIdentifier = Self.category
        content.threadIdentifier = Self.category
        content.userInfo = [Self.trackerKey: reminder.trackerId.uuidString]
        // Date parts without a time zone: it fires at this time of day wherever the
        // phone is by then.
        let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: reminder.fireAt)
        try? await center.add(UNNotificationRequest(
            identifier: reminder.id, content: content,
            trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
        ))
    }

    func removePending(_ ids: [String]) {
        guard !ids.isEmpty else { return }
        center.removePendingNotificationRequests(withIdentifiers: ids)
    }

    func delivered() async -> [(id: String, trackerId: UUID)] {
        await withCheckedContinuation { continuation in
            center.getDeliveredNotifications { notifications in
                continuation.resume(returning: notifications.compactMap { notification in
                    let request = notification.request
                    return (request.content.userInfo[Self.trackerKey] as? String)
                        .flatMap(UUID.init)
                        .map { (id: request.identifier, trackerId: $0) }
                })
            }
        }
    }

    func removeDelivered(_ ids: [String]) {
        guard !ids.isEmpty else { return }
        center.removeDeliveredNotifications(withIdentifiers: ids)
    }
}
