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

    @ObservationIgnored private let isPremium: () -> Bool

    init(
        modelContext: ModelContext,
        isPremium: @escaping () -> Bool = { RevenueCatService.shared.isPremium }
    ) {
        self.modelContext = modelContext
        self.isPremium = isPremium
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

    /// How many more trackers the plan allows, or nil for no limit.
    var room: Int? { FreeTierLimits.room(active: trackerItems.count, isPremium: isPremium()) }

    var canCreateTracker: Bool { room != 0 }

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

    var groups: [TrackerGroup] { TrackerGroup.groups(of: trackerItems, in: categories) }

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

    enum CreateResult: Equatable {
        case created
        /// Nothing was added. Show the paywall.
        case limitReached
        /// Nothing was added, and `lastError` says so.
        case failed
    }

    func createItem(
        name: String,
        categoryId: UUID,
        reminderIntervalDays: Int?,
        iconName: String
    ) -> CreateResult {
        create([TrackerStore.NewTracker(
            name: name, categoryId: categoryId, reminderIntervalDays: reminderIntervalDays, iconName: iconName
        )])
    }

    func create(_ new: [TrackerStore.NewTracker]) -> CreateResult {
        do {
            try TrackerStore.createTrackers(new, isPremium: isPremium(), in: modelContext)
        } catch is TrackerLimitReached {
            return .limitReached
        } catch {
            lastError = String(localized: "error.saveFailed")
            AnalyticsService.shared.trackError("create_tracker", error: error)
            return .failed
        }
        guard save() else { return .failed }
        for _ in new { AnalyticsService.shared.trackItemCreated() }
        return .created
    }

    /// A new tracker needs a category, and all of them can be deleted on another
    /// device.
    func restoreDefaultCategories() {
        do {
            try DataSeeder.seedDefaultCategoriesIfNeeded(modelContext: modelContext)
        } catch {
            AnalyticsService.shared.trackError("restore_categories", error: error)
        }
        save()
    }

    // MARK: - Archive

    func archiveItem(_ item: TrackerItem) {
        TrackerStore.archive(item)
        save()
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
        item.reminderIntervalDays = SyncPolicy.validInterval(reminderIntervalDays)
        item.iconName = iconName
        item.markEdited()
        save()
    }

    // MARK: - Update Sort Order

    func updateSortOrder(for item: TrackerItem, newOrder: Int) {
        item.sortOrder = newOrder
        item.markEdited()
        save()
    }

    // MARK: - Persistence

    /// Every write ends here. The announcement brings the change back to this and
    /// every other screen through `localDataDidChange`.
    @discardableResult
    private func save() -> Bool {
        do {
            try modelContext.save()
            lastError = nil
        } catch {
            // Otherwise the screen would keep showing something that isn't stored.
            modelContext.rollback()
            reload()
            lastError = String(localized: "error.saveFailed")
            AnalyticsService.shared.trackError("save_failed", error: error)
            return false
        }
        SupabaseService.shared.localDataChanged()
        return true
    }
}
