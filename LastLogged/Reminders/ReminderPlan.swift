import Foundation

/// What the plan needs to know about one tracker.
struct ReminderTracker: Equatable, Sendable {
    let id: UUID
    var name: String
    var intervalDays: Int
    var lastCompletedAt: Date?
    var createdAt: Date
    /// Any moment on the day the user asked to be reminded again.
    var snoozedUntil: Date?
}

struct PlannedReminder: Equatable, Sendable {
    let trackerId: UUID
    let name: String
    let fireAt: Date
    /// Calendar days between the last log and `fireAt`, so the text is right when it
    /// is read. nil if the tracker was never logged.
    let daysSinceLast: Int?
    let id: String
}

/// Decides which reminders to hand to iOS. The dates match `ReminderPlan.kt`:
///
/// - the day a tracker is due, counted in calendar days from the last log, or from
///   the day it was created;
/// - every day for the week after that;
/// - then once a week until it's logged.
///
/// A snooze skips everything before the day it names, and adds that day.
struct ReminderPlan: Equatable, Sendable {
    /// iOS keeps the soonest 64 per app and silently drops the rest.
    static let systemLimit = 64
    static let dailyForDays = 7
    static let thenEveryDays = 7
    /// Enough for about six weeks of silence. Opening the app plans further ahead.
    static let perTracker = 12

    /// Soonest first.
    private(set) var reminders: [PlannedReminder] = []
    /// Trackers whose next reminder didn't fit. They are the ones due last, and get
    /// a place as soon as another is logged.
    private(set) var waitingCount = 0

    static let empty = ReminderPlan()

    private init() {}

    init(trackers: [ReminderTracker], time: ReminderTime, now: Date, calendar: Calendar) {
        let all = trackers.map { Self.reminders(for: $0, time: time, now: now, calendar: calendar) }
        // Every tracker gets its next reminder before any gets a second one.
        let next = Self.sorted(all.compactMap(\.first))
        guard next.count < Self.systemLimit else {
            reminders = Array(next.prefix(Self.systemLimit))
            waitingCount = next.count - reminders.count
            return
        }
        let later = Self.sorted(all.flatMap { $0.dropFirst() })
        reminders = Self.sorted(next + later.prefix(Self.systemLimit - next.count))
    }

    private static func sorted(_ reminders: [PlannedReminder]) -> [PlannedReminder] {
        reminders.sorted { ($0.fireAt, $0.id) < ($1.fireAt, $1.id) }
    }

    // MARK: - One tracker

    static func dueDay(of tracker: ReminderTracker, calendar: Calendar) -> Date? {
        guard tracker.intervalDays > 0 else { return nil }
        let start = calendar.startOfDay(for: tracker.lastCompletedAt ?? tracker.createdAt)
        return calendar.date(byAdding: .day, value: tracker.intervalDays, to: start).map(calendar.startOfDay)
    }

    /// Whether a reminder that is already on screen still says something true.
    static func isAsking(_ tracker: ReminderTracker, now: Date, calendar: Calendar) -> Bool {
        let today = calendar.startOfDay(for: now)
        guard let due = dueDay(of: tracker, calendar: calendar), due <= today else { return false }
        return tracker.snoozedUntil.map { calendar.startOfDay(for: $0) <= today } ?? true
    }

    static func reminders(
        for tracker: ReminderTracker, time: ReminderTime, now: Date, calendar: Calendar
    ) -> [PlannedReminder] {
        guard let due = dueDay(of: tracker, calendar: calendar) else { return [] }
        let snooze = tracker.snoozedUntil.map(calendar.startOfDay)
        let lastDay = tracker.lastCompletedAt.map(calendar.startOfDay)
        let first = max(due, calendar.startOfDay(for: now), snooze ?? .distantPast)

        var result: [PlannedReminder] = []
        var offset = 0
        while result.count < perTracker {
            guard let day = calendar.date(byAdding: .day, value: offset, to: first).map(calendar.startOfDay) else {
                break
            }
            offset += 1
            let overdue = days(from: due, to: day, calendar: calendar)
            guard overdue <= dailyForDays || overdue % thenEveryDays == 0 || day == snooze else { continue }
            // A time skipped by a clock change moves to the next one that exists.
            guard let fireAt = calendar.date(
                bySettingHour: time.hour, minute: time.minute, second: 0, of: day,
                matchingPolicy: .nextTime, repeatedTimePolicy: .first
            ) else { break }
            guard fireAt > now else { continue }
            let parts = calendar.dateComponents([.year, .month, .day], from: day)
            result.append(PlannedReminder(
                trackerId: tracker.id,
                name: tracker.name,
                fireAt: fireAt,
                daysSinceLast: lastDay.map { days(from: $0, to: day, calendar: calendar) },
                id: "\(tracker.id.uuidString)/\(parts.year ?? 0)-\(parts.month ?? 0)-\(parts.day ?? 0)"
            ))
        }
        return result
    }

    private static func days(from start: Date, to end: Date, calendar: Calendar) -> Int {
        calendar.dateComponents([.day], from: start, to: end).day ?? 0
    }
}
