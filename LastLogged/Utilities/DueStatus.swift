import Foundation

enum UrgencyLevel: Sendable {
    case onSchedule
    case approaching
    case overdue
    case neutral
}

/// When a tracker is due, for every screen and the widget.
///
/// Counts calendar days, like `ReminderPlan`, so the app says "due today" on the day the
/// reminder arrives.
struct DueStatus: Equatable, Sendable {
    /// The last stretch of the interval in which a tracker counts as due soon.
    static let soonFrom = 0.75

    let level: UrgencyLevel
    /// Zero on the day it's due, negative after that. nil without a reminder, or
    /// without a first log to count from.
    let daysLeft: Int?
    let dueOn: Date?
    private let neverLogged: Bool

    init(lastCompletedAt: Date?, intervalDays: Int?, now: Date = Date(), calendar: Calendar = .current) {
        neverLogged = lastCompletedAt == nil
        guard let intervalDays, intervalDays > 0 else {
            level = .neutral
            daysLeft = nil
            dueOn = nil
            return
        }
        guard let lastCompletedAt else {
            level = .overdue
            daysLeft = nil
            dueOn = nil
            return
        }
        let lastDay = calendar.startOfDay(for: lastCompletedAt)
        let days = calendar.dateComponents([.day], from: lastDay, to: calendar.startOfDay(for: now)).day ?? 0
        let left = intervalDays - days
        daysLeft = left
        dueOn = calendar.date(byAdding: .day, value: intervalDays, to: lastDay)

        // The day it's due it turns from soon to overdue at the hour of the last log.
        let elapsed = now.timeIntervalSince(lastCompletedAt) / (Double(intervalDays) * 86_400)
        if left < 0 || (left == 0 && elapsed > 1) {
            level = .overdue
        } else if left == 0 || elapsed >= Self.soonFrom {
            level = .approaching
        } else {
            level = .onSchedule
        }
    }

    /// Always shown with the color, which on its own says nothing to many people.
    var text: String {
        guard level != .neutral else { return String(localized: "No reminder") }
        guard let daysLeft else { return String(localized: "Due for its first log") }
        switch daysLeft {
        case ..<0: return String(localized: "\(-daysLeft) days overdue")
        case 0: return String(localized: "Due today")
        case 1: return String(localized: "Due tomorrow")
        default: return String(localized: "Due in \(daysLeft) days")
        }
    }

    var icon: String {
        switch level {
        case .onSchedule: return "checkmark.circle"
        case .approaching: return "clock"
        case .overdue: return "exclamationmark.triangle.fill"
        case .neutral: return "bell.slash"
        }
    }

    /// How much of the interval has gone by, so that three days late on a weekly
    /// tracker comes before three days late on a yearly one.
    static func score(lastCompletedAt: Date?, intervalDays: Int?, now: Date) -> Double {
        guard let intervalDays, intervalDays > 0 else { return -1 }
        guard let lastCompletedAt else { return .greatestFiniteMagnitude }
        return now.timeIntervalSince(lastCompletedAt) / (Double(intervalDays) * 86_400)
    }
}

enum ElapsedText {
    /// "3 months ago", or "Never logged".
    static func string(since date: Date?, now: Date = Date()) -> String {
        guard let date else { return String(localized: "Never logged") }
        guard now.timeIntervalSince(date) >= 60 else { return String(localized: "Just now") }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        formatter.formattingContext = .standalone
        return formatter.localizedString(for: date, relativeTo: now)
    }
}
