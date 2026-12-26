import Foundation
import os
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

    var elapsedTimeDescription: String { ElapsedText.string(since: lastCompletedAt) }

    func due(at now: Date) -> DueStatus {
        DueStatus(lastCompletedAt: lastCompletedAt, intervalDays: reminderIntervalDays, now: now)
    }

    var urgencyLevel: UrgencyLevel { urgencyLevel(at: Date()) }

    func urgencyLevel(at now: Date) -> UrgencyLevel { due(at: now).level }
}

final class WidgetDataProvider: Sendable {
    static let shared = WidgetDataProvider()

    private let url: URL?
    /// One per process. A failure isn't kept, so the widget recovers once the app
    /// has moved the database to this version.
    private let container = OSAllocatedUnfairLock<ModelContainer?>(initialState: nil)

    init(url: URL? = LocalStore.sharedURL) {
        self.url = url
    }

    /// Reads premium status from App Group UserDefaults (written by RevenueCatService)
    var isPremium: Bool {
        let defaults = UserDefaults(suiteName: LocalStore.appGroup)
        return defaults?.bool(forKey: "isPremium") ?? false
    }

    /// nil outside the app group, where there is nothing to share. Never migrates:
    /// throws `LocalStore.OpenError.needsApp` until the app has.
    func sharedModelContainer() throws -> ModelContainer? {
        guard let url else { return nil }
        return try container.withLock { cached in
            if let cached { return cached }
            let opened = try LocalStore.openWithoutMigrating(url: url)
            cached = opened
            return opened
        }
    }

    /// What a widget shows: everything, one category or one tracker.
    enum Scope: Equatable, Sendable {
        case all
        case category(UUID)
        case tracker(UUID)
    }

    func getTopOverdueItems(count: Int, scope: Scope = .all, now: Date = Date()) throws -> [OverdueItem] {
        guard let container = try sharedModelContainer() else { return [] }
        return try Self.items(in: ModelContext(container), count: count, scope: scope, now: now)
    }

    static func items(
        in context: ModelContext, count: Int, scope: Scope, now: Date
    ) throws -> [OverdueItem] {
        let categories = Dictionary(
            try context.fetch(TrackerStore.liveCategories()).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }
        )
        let rows = try context.fetch(TrackerStore.activeTrackers()).filter { item in
            switch scope {
            case .all: return true
            case .category(let id): return item.categoryId == id
            case .tracker(let id): return item.id == id
            }
        }
        let items = rows.map { item in
            let category = categories[item.categoryId]
            return OverdueItem(
                id: item.id,
                name: item.name,
                iconName: item.iconName,
                categoryName: category?.name ?? String(localized: "Uncategorized"),
                categoryColorHex: category?.colorHex ?? "#7F8C8D",
                lastCompletedAt: item.lastCompletedAt,
                reminderIntervalDays: item.reminderIntervalDays,
                overdueScore: DueStatus.score(
                    lastCompletedAt: item.lastCompletedAt, intervalDays: item.reminderIntervalDays, now: now
                )
            )
        }
        // By name when equal, so the widget doesn't shuffle on every refresh.
        return Array(items.sorted {
            ($1.overdueScore, $0.name) < ($0.overdueScore, $1.name)
        }.prefix(count))
    }
}
