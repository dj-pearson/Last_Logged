import Combine
import Foundation
import SwiftData

@MainActor
@Observable
final class CategoriesViewModel {
    private(set) var categories: [TrackerCategory] = []
    /// Archived trackers count: they move too when their category is deleted.
    private(set) var trackerCounts: [UUID: Int] = [:]
    var lastError: String?

    @ObservationIgnored private let writer: LocalWriter
    @ObservationIgnored private var changes: AnyCancellable?

    init(modelContext: ModelContext) {
        writer = LocalWriter(context: modelContext)
        reload()
        changes = NotificationCenter.default.publisher(for: .localDataDidChange).sink { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
    }

    func reload() {
        do {
            categories = try writer.context.fetch(TrackerStore.liveCategories())
            trackerCounts = try writer.context.fetch(TrackerStore.liveTrackers())
                .reduce(into: [:]) { $0[$1.categoryId, default: 0] += 1 }
        } catch {
            categories = []
            lastError = String(localized: "Your categories couldn't be read. Close the app and open it again.")
            AnalyticsService.shared.trackError("fetch_categories", error: error)
        }
    }

    func others(than category: TrackerCategory) -> [TrackerCategory] {
        categories.filter { $0.id != category.id }
    }

    /// Returns what to tell the user, or nil when it was saved.
    func save(_ category: TrackerCategory?, name: String, iconName: String, colorHex: String) -> String? {
        do {
            try writer.write("save_category") { context in
                if let category {
                    try TrackerStore.updateCategory(category, name: name, iconName: iconName, colorHex: colorHex, in: context)
                } else {
                    try TrackerStore.createCategory(name: name, iconName: iconName, colorHex: colorHex, in: context)
                }
            }
            return nil
        } catch {
            return LocalWriter.message(for: error)
        }
    }

    func delete(_ category: TrackerCategory, movingTrackersTo replacement: TrackerCategory?) {
        do {
            try writer.write("delete_category") {
                try TrackerStore.deleteCategory(category, movingTrackersTo: replacement, in: $0)
            }
            lastError = nil
        } catch {
            lastError = LocalWriter.message(for: error)
        }
    }

    func move(from source: IndexSet, to destination: Int) {
        do {
            try writer.write("reorder_categories") { _ in
                TrackerStore.reorderCategories(HomeList.moved(categories, from: source, to: destination))
            }
        } catch {
            lastError = LocalWriter.message(for: error)
        }
    }
}
