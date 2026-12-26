import Combine
import Foundation
import Observation
import SwiftData

/// Reminder settings for the screens, and the one place in the app that schedules.
/// It follows every change to the stored rows, so nothing has to call it after a
/// write. `SystemReminderCenter` wraps UNUserNotificationCenter.
@MainActor
@Observable
final class NotificationService {
    static let shared = NotificationService(center: SystemReminderCenter(), preferences: .shared)

    private(set) var access = ReminderAccess.unknown
    /// Trackers that found no place among the 64 reminders iOS holds.
    private(set) var waitingCount = 0
    private(set) var hasReminders = false
    private(set) var mutedIds: Set<UUID>
    private var wasOffered: Bool

    var isEnabled: Bool {
        didSet {
            preferences.isEnabled = isEnabled
            settingsDidChange()
        }
    }

    var time: ReminderTime {
        didSet {
            preferences.time = time
            settingsDidChange()
        }
    }

    /// Whether to explain reminders and offer to turn them on. The system's question
    /// can be asked only once, so it waits until there is something to remind about.
    var shouldOffer: Bool { access == .notAsked && hasReminders && isEnabled && !wasOffered }

    @ObservationIgnored private let center: any ReminderCenter
    @ObservationIgnored private let preferences: ReminderPreferences
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var container: ModelContainer?
    @ObservationIgnored private var changes: AnyCancellable?
    @ObservationIgnored private var running: Task<Void, Never>?
    @ObservationIgnored private var needsRun = false
    @ObservationIgnored private var onSettingsChange: () -> Void = {}

    init(
        center: any ReminderCenter, preferences: ReminderPreferences, now: @escaping () -> Date = { Date() }
    ) {
        self.center = center
        self.preferences = preferences
        self.now = now
        isEnabled = preferences.isEnabled
        time = preferences.time
        mutedIds = preferences.mutedIds
        wasOffered = preferences.wasOffered
    }

    /// Call once at launch.
    func start(container: ModelContainer, onSettingsChange: @escaping () -> Void = {}) {
        self.container = container
        self.onSettingsChange = onSettingsChange
        changes = NotificationCenter.default.publisher(for: .localDataDidChange).sink { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        refresh()
    }

    // MARK: - Scheduling

    /// Runs are never concurrent. Calls made during one are answered by one more,
    /// which sees everything they changed.
    func refresh() {
        needsRun = true
        guard running == nil else { return }
        running = Task {
            while needsRun {
                needsRun = false
                await run()
            }
            running = nil
        }
    }

    /// For callers that iOS may suspend as soon as they return.
    func refreshAndWait() async {
        refresh()
        await running?.value
    }

    private func run() async {
        guard let context = container?.mainContext else { return }
        mutedIds = preferences.mutedIds
        let trackers: [ReminderTracker]
        do {
            trackers = try ReminderScheduler.trackers(in: context, preferences: preferences)
        } catch {
            AnalyticsService.shared.trackError("reminders_read", error: error)
            return
        }
        hasReminders = !trackers.isEmpty
        waitingCount = await ReminderScheduler.apply(
            trackers, isEnabled: isEnabled, time: time, to: center, now: now()
        )
        access = await center.access()
    }

    private func settingsDidChange() {
        refresh()
        onSettingsChange()
    }

    // MARK: - Permission

    /// Call only after telling the user what they'll get.
    func requestAccess() async {
        markOffered()
        access = await center.requestAccess()
        guard access == .allowed else { return }
        await refreshAndWait()
        // Without this the server couldn't reach the phone until the next launch.
        await AppDelegate.registerForPushIfAuthorized()
    }

    func markOffered() {
        wasOffered = true
        preferences.wasOffered = true
    }

    // MARK: - One tracker

    func setMuted(_ isMuted: Bool, trackerId: UUID) {
        if isMuted { mutedIds.insert(trackerId) } else { mutedIds.remove(trackerId) }
        preferences.mutedIds = mutedIds
        refresh()
    }

    func snoozeUntilTomorrow(trackerId: UUID) async {
        let today = Calendar.current.startOfDay(for: now())
        // Old snoozes have no effect any more; drop them while we're here.
        var snoozes = preferences.snoozes.filter { $0.value >= today }
        snoozes[trackerId] = Calendar.current.date(byAdding: .day, value: 1, to: today)
        preferences.snoozes = snoozes
        await refreshAndWait()
    }

    /// Logs a completion without a screen: the "Log Now" action, and Siri or Shortcuts.
    /// False when nothing was logged.
    @discardableResult
    func logFromReminder(trackerId: UUID, in context: ModelContext) async -> Bool {
        do {
            // The tracker may have been deleted since the reminder was scheduled.
            guard let item = try TrackerStore.tracker(id: trackerId, in: context) else { return false }
            TrackerStore.logCompletion(for: item, in: context)
            try context.save()
        } catch {
            context.rollback()
            AnalyticsService.shared.trackError("notification_log_failed", error: error)
            return false
        }
        AnalyticsService.shared.trackItemLogged()
        SupabaseService.shared.localDataChanged()
        await refreshAndWait()
        return true
    }
}
