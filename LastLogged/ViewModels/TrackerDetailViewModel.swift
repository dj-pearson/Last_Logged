import Combine
import Foundation
import SwiftData

@MainActor
@Observable
final class TrackerDetailViewModel {
    private var modelContext: ModelContext
    var item: TrackerItem
    var completionLogs: [CompletionLog] = []
    var totalLogCount: Int = 0
    var isLoadingLogs = true
    var lastError: String?

    @ObservationIgnored private var changes: AnyCancellable?

    init(modelContext: ModelContext, item: TrackerItem) {
        self.modelContext = modelContext
        self.item = item
        fetchCompletionLogs()
        changes = NotificationCenter.default.publisher(for: .localDataDidChange).sink { [weak self] _ in
            MainActor.assumeIsolated { self?.reloadIfPresent() }
        }
    }

    /// After a sign-out the tracker itself is gone and must not be read.
    private func reloadIfPresent() {
        guard item.modelContext != nil else {
            completionLogs = []
            totalLogCount = 0
            return
        }
        fetchCompletionLogs()
    }

    func fetchCompletionLogs() {
        isLoadingLogs = true
        do {
            let allLogs = try modelContext.fetch(TrackerStore.liveLogs(for: item.id))
            totalLogCount = allLogs.count
            let isPremium = RevenueCatService.shared.isPremium
            if isPremium {
                completionLogs = allLogs
            } else {
                completionLogs = Array(allLogs.prefix(FreeTierLimits.maxHistoryPerItem))
            }
        } catch {
            completionLogs = []
            totalLogCount = 0
            AnalyticsService.shared.trackError("fetch_completion_logs", error: error)
        }
        isLoadingLogs = false
    }

    var category: TrackerCategory? {
        let categoryId = item.categoryId
        let descriptor = FetchDescriptor<TrackerCategory>(
            predicate: #Predicate { $0.id == categoryId && $0.deletedAt == nil }
        )
        return try? modelContext.fetch(descriptor).first
    }

    func archiveItem() {
        item.isArchived = true
        item.markEdited()
        save()
        SupabaseService.shared.scheduleSync()
    }

    func updateItem(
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
        SupabaseService.shared.scheduleSync()
    }

    private func save() {
        do {
            try modelContext.save()
            lastError = nil
        } catch {
            lastError = String(localized: "error.saveFailed")
            AnalyticsService.shared.trackError("detail_save_failed", error: error)
        }
    }
}
