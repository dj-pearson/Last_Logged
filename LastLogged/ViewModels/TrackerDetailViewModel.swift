import Combine
import Foundation
import SwiftData

@MainActor
@Observable
final class TrackerDetailViewModel {
    let item: TrackerItem
    let actions: TrackerActions
    private(set) var isLoadingLogs = true
    /// The tracker was deleted or its account signed out. `item` must not be read.
    private(set) var isGone = false
    private(set) var stats: TrackerStats
    private(set) var now: Date
    private(set) var loadError: String?

    private var allLogs: [CompletionLog] = []

    @ObservationIgnored private let modelContext: ModelContext
    @ObservationIgnored private let isPremium: () -> Bool
    @ObservationIgnored private let clock: () -> Date
    @ObservationIgnored private var changes: AnyCancellable?

    init(
        modelContext: ModelContext,
        item: TrackerItem,
        isPremium: @escaping () -> Bool = { RevenueCatService.shared.isPremium },
        clock: @escaping () -> Date = { Date() },
        actions: TrackerActions? = nil
    ) {
        self.modelContext = modelContext
        self.item = item
        self.isPremium = isPremium
        self.clock = clock
        self.actions = actions ?? TrackerActions(context: modelContext, now: clock)
        now = clock()
        stats = TrackerStats(dates: [], intervalDays: nil, now: clock())
        reload()
        changes = NotificationCenter.default.publisher(for: .localDataDidChange).sink { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
    }

    func reload() {
        guard item.modelContext != nil, !item.isDeleted, item.deletedAt == nil else {
            isGone = true
            allLogs = []
            return
        }
        now = clock()
        do {
            allLogs = try modelContext.fetch(TrackerStore.liveLogs(for: item.id))
            loadError = nil
        } catch {
            allLogs = []
            loadError = String(localized: "The history couldn't be read. Close the app and open it again.")
            AnalyticsService.shared.trackError("fetch_completion_logs", error: error)
        }
        // From the whole history, including what the free plan doesn't list.
        stats = TrackerStats(dates: allLogs.map(\.completedAt), intervalDays: item.reminderIntervalDays, now: now)
        isLoadingLogs = false
    }

    // MARK: - History

    /// Reads the plan each time, so buying Premium shows the rest at once.
    var completionLogs: [CompletionLog] {
        isPremium() ? allLogs : Array(allLogs.prefix(FreeTierLimits.maxHistoryPerItem))
    }

    var hiddenLogCount: Int { allLogs.count - completionLogs.count }

    // MARK: - Status

    var due: DueStatus {
        DueStatus(lastCompletedAt: item.lastCompletedAt, intervalDays: item.reminderIntervalDays, now: now)
    }

    var category: TrackerCategory? {
        guard !isGone else { return nil }
        let categoryId = item.categoryId
        let descriptor = FetchDescriptor<TrackerCategory>(
            predicate: #Predicate { $0.id == categoryId && $0.deletedAt == nil }
        )
        return try? modelContext.fetch(descriptor).first
    }
}
