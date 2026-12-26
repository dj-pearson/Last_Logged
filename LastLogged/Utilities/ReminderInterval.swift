import Foundation

/// A reminder interval the way people say it: a number and a unit.
struct ReminderInterval: Equatable, Sendable {
    /// Counted in days the same way on every platform.
    enum Unit: Int, CaseIterable, Identifiable, Sendable {
        case days = 1
        case weeks = 7
        case months = 30
        case years = 365

        var id: Self { self }

        var name: String {
            switch self {
            case .days: return String(localized: "Days")
            case .weeks: return String(localized: "Weeks")
            case .months: return String(localized: "Months")
            case .years: return String(localized: "Years")
            }
        }

        var largestValue: Int { ReminderInterval.maxDays / rawValue }
    }

    /// The server refuses anything longer.
    static let maxDays = 3650

    var value: Int
    var unit: Unit

    init(value: Int, unit: Unit) {
        self.value = value
        self.unit = unit
    }

    /// Picks the largest unit that fits exactly.
    init(days: Int) {
        let days = min(max(days, 1), Self.maxDays)
        unit = Unit.allCases.last { days % $0.rawValue == 0 } ?? .days
        value = days / unit.rawValue
    }

    /// The nearest interval the server accepts.
    var clamped: ReminderInterval {
        ReminderInterval(value: min(max(value, 1), unit.largestValue), unit: unit)
    }

    /// For a text field. A number format would hand over what was typed only once the
    /// field loses focus, and tapping Save doesn't take it away.
    var typedValue: String {
        get { value == 0 ? "" : String(value) }
        set { value = newValue.compactMap(\.wholeNumberValue).prefix(5).reduce(0) { $0 * 10 + $1 } }
    }

    var days: Int { clamped.value * unit.rawValue }

    /// "Every 2 years"
    var text: String {
        switch unit {
        case .days: return String(localized: "Every \(value) days")
        case .weeks: return String(localized: "Every \(value) weeks")
        case .months: return String(localized: "Every \(value) months")
        case .years: return String(localized: "Every \(value) years")
        }
    }

    /// "2 years"
    var lengthText: String {
        switch unit {
        case .days: return String(localized: "\(value) days")
        case .weeks: return String(localized: "\(value) weeks")
        case .months: return String(localized: "\(value) months")
        case .years: return String(localized: "\(value) years")
        }
    }

    static func text(days: Int?) -> String {
        guard let days, days > 0 else { return String(localized: "No reminder") }
        return ReminderInterval(days: days).text
    }
}
