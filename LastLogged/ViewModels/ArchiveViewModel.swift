import Combine
import Foundation
import SwiftData

@MainActor
@Observable
final class ArchiveViewModel {
    private(set) var items: [TrackerItem] = []
    var lastError: String?
    /// Set when there is no room for the tracker that should come back.
    var needsPremium = false

    @ObservationIgnored private let writer: LocalWriter
    @ObservationIgnored private let isPremium: () -> Bool
    @ObservationIgnored private var changes: AnyCancellable?

    init(modelContext: ModelContext, isPremium: @escaping () -> Bool = { RevenueCatService.shared.isPremium }) {
        writer = LocalWriter(context: modelContext)
        self.isPremium = isPremium
        reload()
        changes = NotificationCenter.default.publisher(for: .localDataDidChange).sink { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
    }

    func reload() {
        do {
            items = try writer.context.fetch(TrackerStore.liveTrackers()).filter(\.isArchived)
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        } catch {
            items = []
            lastError = String(localized: "The archive couldn't be read. Close the app and open it again.")
            AnalyticsService.shared.trackError("fetch_archive", error: error)
        }
    }

    func restore(_ item: TrackerItem) {
        do {
            try writer.write("restore_tracker") { try TrackerStore.restore(item, isPremium: isPremium(), in: $0) }
            lastError = nil
        } catch is TrackerLimitReached {
            needsPremium = true
        } catch {
            lastError = LocalWriter.message(for: error)
        }
    }

    func deletePermanently(_ item: TrackerItem) {
        do {
            try writer.write("delete_tracker") { try TrackerStore.deleteTracker(item, in: $0) }
            lastError = nil
        } catch {
            lastError = LocalWriter.message(for: error)
        }
    }
}
