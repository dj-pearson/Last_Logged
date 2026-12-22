import Combine
import Foundation
import SwiftData

@MainActor
@Observable
final class HomeViewModel {
    private var modelContext: ModelContext

    var trackerItems: [TrackerItem] = []
    var categories: [TrackerCategory] = []
    var lastError: String?
    @ObservationIgnored private var changes: AnyCancellable?

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
        reload()
        // Delivered synchronously, so a wiped store is reread before SwiftUI can
        // draw a row whose model is gone.
        changes = NotificationCenter.default.publisher(for: .localDataDidChange).sink { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
    }

    func reload() {
        fetchItems()
        fetchCategories()
    }

    // MARK: - Free Tier

    var canCreateTracker: Bool {
        RevenueCatService.shared.isPremium || trackerItems.count < FreeTierLimits.maxTrackers
    }

    // MARK: - Fetch

    func fetchItems() {
        do {
            trackerItems = try modelContext.fetch(TrackerStore.activeTrackers())
        } catch {
            trackerItems = []
            AnalyticsService.shared.trackError("fetch_items", error: error)
        }
    }

    func fetchCategories() {
        do {
            categories = try modelContext.fetch(TrackerStore.liveCategories())
        } catch {
            categories = []
            AnalyticsService.shared.trackError("fetch_categories", error: error)
        }
    }

    // MARK: - Grouped Items

    var itemsByCategory: [(category: TrackerCategory, items: [TrackerItem])] {
        categories.compactMap { category in
            let items = trackerItems.filter { $0.categoryId == category.id }
            guard !items.isEmpty else { return nil }
            return (category: category, items: items)
        }
    }

    // MARK: - Sorted by Most Overdue

    var itemsSortedByOverdue: [TrackerItem] {
        trackerItems.sorted { a, b in
            overdueScore(for: a) > overdueScore(for: b)
        }
    }

    private func overdueScore(for item: TrackerItem) -> Double {
        guard let interval = item.reminderIntervalDays, interval > 0 else {
            // No reminder interval — treat as lowest priority
            return item.lastCompletedAt == nil ? 0.5 : 0.0
        }
        guard let lastCompleted = item.lastCompletedAt else {
            // Never completed with a reminder interval — most overdue
            return Double.greatestFiniteMagnitude
        }
        let elapsed = Date().timeIntervalSince(lastCompleted)
        let intervalSeconds = Double(interval) * 86400
        return elapsed / intervalSeconds
    }

    // MARK: - Create

    func createItem(
        name: String,
        categoryId: UUID,
        reminderIntervalDays: Int?,
        iconName: String
    ) {
        let maxSortOrder = trackerItems
            .filter { $0.categoryId == categoryId }
            .map(\.sortOrder)
            .max() ?? -1

        let item = TrackerItem(
            name: name,
            categoryId: categoryId,
            reminderIntervalDays: reminderIntervalDays,
            sortOrder: maxSortOrder + 1,
            iconName: iconName
        )
        modelContext.insert(item)
        save()
        fetchItems()
        scheduleNotifications()
        triggerSync()
        AnalyticsService.shared.trackItemCreated()
    }

    // MARK: - Archive

    func archiveItem(_ item: TrackerItem) {
        item.isArchived = true
        item.markEdited()
        save()
        fetchItems()
        scheduleNotifications()
        triggerSync()
    }

    // MARK: - Log Completion

    struct LogUndoInfo {
        let completionLog: CompletionLog
        let item: TrackerItem
    }

    @discardableResult
    func logCompletion(for item: TrackerItem, completedAt: Date = Date(), notes: String? = nil) -> LogUndoInfo {
        let log = TrackerStore.logCompletion(for: item, at: completedAt, notes: notes, in: modelContext)
        save()
        fetchItems()
        scheduleNotifications()
        triggerSync()
        AnalyticsService.shared.trackItemLogged()
        return LogUndoInfo(completionLog: log, item: item)
    }

    func undoLog(_ info: LogUndoInfo) {
        // Signing out inside the undo window takes the log with it.
        guard info.completionLog.modelContext != nil else { return }
        do {
            try TrackerStore.deleteLog(info.completionLog, in: modelContext)
        } catch {
            AnalyticsService.shared.trackError("undo_log", error: error)
        }
        save()
        fetchItems()
        scheduleNotifications()
        triggerSync()
    }

    // MARK: - Update Item

    func updateItem(
        _ item: TrackerItem,
        name: String,
        categoryId: UUID,
        reminderIntervalDays: Int?,
        iconName: String
    ) {
        item.name = name
        item.categoryId = categoryId
        item.reminderIntervalDays = reminderIntervalDays
        item.iconName = iconName
        item.markEdited()
        save()
        fetchItems()
        scheduleNotifications()
        triggerSync()
    }

    // MARK: - Update Sort Order

    func updateSortOrder(for item: TrackerItem, newOrder: Int) {
        item.sortOrder = newOrder
        item.markEdited()
        save()
        fetchItems()
        triggerSync()
    }

    // MARK: - Notifications

    private func scheduleNotifications() {
        let context = modelContext
        Task {
            await NotificationService.shared.rescheduleAllNotifications(modelContext: context)
        }
    }

    // MARK: - Sync

    private func triggerSync() {
        SupabaseService.shared.scheduleSync()
    }

    // MARK: - Persistence

    private func save() {
        do {
            try modelContext.save()
            lastError = nil
        } catch {
            lastError = String(localized: "error.saveFailed")
            AnalyticsService.shared.trackError("save_failed", error: error)
        }
    }
}
