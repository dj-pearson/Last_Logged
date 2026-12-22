import Foundation

enum HomeSort: String, CaseIterable, Identifiable, Sendable {
    case mostOverdue, name, recentlyLogged, manual

    var id: Self { self }

    var title: String {
        switch self {
        case .mostOverdue: return String(localized: "Most Overdue")
        case .name: return String(localized: "Name")
        case .recentlyLogged: return String(localized: "Recently Logged")
        case .manual: return String(localized: "My Order")
        }
    }
}

enum HomeFilter: String, CaseIterable, Identifiable, Sendable {
    case all, overdue, dueSoon

    var id: Self { self }

    var title: String {
        switch self {
        case .all: return String(localized: "All Trackers")
        case .overdue: return String(localized: "Overdue")
        case .dueSoon: return String(localized: "Due Soon")
        }
    }

    func includes(_ level: UrgencyLevel) -> Bool {
        switch self {
        case .all: return true
        case .overdue: return level == .overdue
        case .dueSoon: return level == .approaching
        }
    }
}

/// Searching, filtering and sorting for Home, apart from the database and the screen.
enum HomeList {
    struct Entry: Equatable, Sendable {
        let id: UUID
        let name: String
        let categoryName: String
        let sortOrder: Int
        let lastCompletedAt: Date?
        let intervalDays: Int?

        func due(at now: Date, calendar: Calendar = .current) -> DueStatus {
            DueStatus(lastCompletedAt: lastCompletedAt, intervalDays: intervalDays, now: now, calendar: calendar)
        }

        fileprivate func score(at now: Date) -> Double {
            DueStatus.score(lastCompletedAt: lastCompletedAt, intervalDays: intervalDays, now: now)
        }
    }

    static func arranged(
        _ entries: [Entry], query: String, filter: HomeFilter, sort: HomeSort, now: Date
    ) -> [Entry] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let shown = entries.filter { entry in
            guard filter.includes(entry.due(at: now).level) else { return false }
            return query.isEmpty
                || entry.name.localizedStandardContains(query)
                || entry.categoryName.localizedStandardContains(query)
        }
        return shown.sorted { a, b in
            switch sort {
            case .mostOverdue:
                let scores = (a.score(at: now), b.score(at: now))
                if scores.0 != scores.1 { return scores.0 > scores.1 }
            case .recentlyLogged:
                let dates = (a.lastCompletedAt ?? .distantPast, b.lastCompletedAt ?? .distantPast)
                if dates.0 != dates.1 { return dates.0 > dates.1 }
            case .manual:
                if a.sortOrder != b.sortOrder { return a.sortOrder < b.sortOrder }
            case .name:
                break
            }
            return isBefore(a, b)
        }
    }

    /// Ends with the id, so equal names keep their places between two reloads.
    private static func isBefore(_ a: Entry, _ b: Entry) -> Bool {
        switch a.name.localizedStandardCompare(b.name) {
        case .orderedAscending: return true
        case .orderedDescending: return false
        case .orderedSame: return a.id.uuidString < b.id.uuidString
        }
    }

    /// One line about the whole list.
    static func summary(of entries: [Entry], now: Date) -> String? {
        let overdue = entries.filter { $0.due(at: now).level == .overdue }.count
        if overdue > 0 { return String(localized: "\(overdue) trackers are overdue") }
        let next = entries
            .compactMap { entry in entry.due(at: now).daysLeft.map { (entry, $0) } }
            .min { ($0.1, $0.0.name) < ($1.1, $1.0.name) }
        guard let next else { return nil }
        return String(localized: "Next up: \(next.0.name). \(next.0.due(at: now).text).")
    }

    /// The order after dragging the rows at `source` to just before `destination`, both
    /// counted before the move, which is how SwiftUI reports a drag.
    static func moved<Element>(_ elements: [Element], from source: IndexSet, to destination: Int) -> [Element] {
        let dragged = source.map { elements[$0] }
        let before = elements.indices.filter { $0 < destination && !source.contains($0) }.map { elements[$0] }
        let after = elements.indices.filter { $0 >= destination && !source.contains($0) }.map { elements[$0] }
        return before + dragged + after
    }
}
