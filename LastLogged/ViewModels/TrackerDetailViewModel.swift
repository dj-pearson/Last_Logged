import Combine
import Foundation
import SwiftData

@MainActor
@Observable
final class TrackerDetailViewModel {
    let item: TrackerItem
    private(set) var isLoadingLogs = true
    /// The tracker was deleted or its account signed out. `item` must not be read.
    private(set) var isGone = false
    var lastError: String?

    private var allLogs: [CompletionLog] = []

    @ObservationIgnored private let modelContext: ModelContext
    @ObservationIgnored private let isPremium: () -> Bool
    @ObservationIgnored private var changes: AnyCancellable?

    init(
        modelContext: ModelContext,
        item: TrackerItem,
        isPremium: @escaping () -> Bool = { RevenueCatService.shared.isPremium }
    ) {
        self.modelContext = modelContext
        self.item = item
        self.isPremium = isPremium
        reload()
        changes = NotificationCenter.default.publisher(for: .localDataDidChange).sink { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
    }

    // MARK: - History

    /// Reads the plan each time, so buying Premium shows the rest at once.
    var completionLogs: [CompletionLog] {
        isPremium() ? allLogs : Array(allLogs.prefix(FreeTierLimits.maxHistoryPerItem))
    }

    var hiddenLogCount: Int { allLogs.count - completionLogs.count }

    func reload() {
        guard item.modelContext != nil, !item.isDeleted, item.deletedAt == nil else {
            isGone = true
            allLogs = []
            return
        }
        do {
            allLogs = try modelContext.fetch(TrackerStore.liveLogs(for: item.id))
        } catch {
            allLogs = []
            AnalyticsService.shared.trackError("fetch_completion_logs", error: error)
        }
        isLoadingLogs = false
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
