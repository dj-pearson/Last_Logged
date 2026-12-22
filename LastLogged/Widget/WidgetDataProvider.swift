import Foundation
import SwiftData

struct OverdueItem: Sendable {
    let id: UUID
    let name: String
    let iconName: String
    let categoryName: String
    let categoryColorHex: String
    let lastCompletedAt: Date?
    let reminderIntervalDays: Int?
    let overdueScore: Double

    var elapsedTimeDescription: String {
        guard let lastCompletedAt else { return "Never logged" }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return formatter.localizedString(for: lastCompletedAt, relativeTo: Date())
    }

    var urgencyLevel: UrgencyLevel { urgencyLevel(at: Date()) }

    func urgencyLevel(at now: Date) -> UrgencyLevel {
        guard let reminderIntervalDays, reminderIntervalDays > 0 else { return .neutral }
        guard let lastCompletedAt else { return .overdue }
        let elapsed = now.timeIntervalSince(lastCompletedAt)
        let interval = Double(reminderIntervalDays) * 86400
        let ratio = elapsed / interval
        if ratio > 1.0 { return .overdue }
        if ratio >= 0.75 { return .approaching }
        return .onSchedule
    }
}

enum UrgencyLevel: Sendable {
    case onSchedule
    case approaching
    case overdue
    case neutral
}

final class WidgetDataProvider: Sendable {
    static let shared = WidgetDataProvider()

    private init() {}

    /// Reads premium status from App Group UserDefaults (written by RevenueCatService)
    var isPremium: Bool {
        let defaults = UserDefaults(suiteName: LocalStore.appGroup)
        return defaults?.bool(forKey: "isPremium") ?? false
    }

    func makeSharedModelContainer() -> ModelContainer? {
        // Outside the app group there is nothing to share.
        guard let url = LocalStore.sharedURL else { return nil }
        return try? LocalStore.makeContainer(url: url)
    }

    func getTopOverdueItems(count: Int) -> [OverdueItem] {
        guard let container = makeSharedModelContainer() else { return [] }
        let context = ModelContext(container)

        guard let items = try? context.fetch(TrackerStore.activeTrackers()),
              let categories = try? context.fetch(TrackerStore.liveCategories()) else {
            return []
        }

        let categoryMap = Dictionary(uniqueKeysWithValues: categories.map { ($0.id, $0) })

        let overdueItems: [OverdueItem] = items.map { item in
            let category = categoryMap[item.categoryId]
            let score = overdueScore(for: item)

            return OverdueItem(
                id: item.id,
                name: item.name,
                iconName: item.iconName,
                categoryName: category?.name ?? "Uncategorized",
                categoryColorHex: category?.colorHex ?? "#888888",
                lastCompletedAt: item.lastCompletedAt,
                reminderIntervalDays: item.reminderIntervalDays,
                overdueScore: score
            )
        }

        return Array(
            overdueItems
                .sorted { $0.overdueScore > $1.overdueScore }
                .prefix(count)
        )
    }

    private func overdueScore(for item: TrackerItem) -> Double {
        guard let intervalDays = item.reminderIntervalDays, intervalDays > 0 else {
            return -1.0
        }
        guard let lastCompleted = item.lastCompletedAt else {
            return Double.greatestFiniteMagnitude
        }
        let elapsed = Date().timeIntervalSince(lastCompleted)
        let interval = Double(intervalDays) * 86400
        return elapsed / interval
    }
}
