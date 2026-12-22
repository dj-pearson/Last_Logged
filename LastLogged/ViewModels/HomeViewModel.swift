import Combine
import Foundation
import SwiftData

@MainActor
@Observable
final class HomeViewModel {
    private(set) var trackerItems: [TrackerItem] = []
    private(set) var categories: [TrackerCategory] = []
    /// Moves on with every reload, so a list left open overnight is right in the morning.
    private(set) var now: Date
    var lastError: String?

    var query = ""
    var sort: HomeSort {
        didSet { defaults.set(sort.rawValue, forKey: Self.sortKey) }
    }
    var filter: HomeFilter {
        didSet { defaults.set(filter.rawValue, forKey: Self.filterKey) }
    }

    let actions: TrackerActions

    static let sortKey = "home.sort"
    static let filterKey = "home.filter"

    @ObservationIgnored private let modelContext: ModelContext
    @ObservationIgnored private let writer: LocalWriter
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let isPremium: () -> Bool
    @ObservationIgnored private let clock: () -> Date
    @ObservationIgnored private var changes: AnyCancellable?

    init(
        modelContext: ModelContext,
        isPremium: @escaping () -> Bool = { RevenueCatService.shared.isPremium },
        defaults: UserDefaults = .standard,
        clock: @escaping () -> Date = { Date() },
        actions: TrackerActions? = nil
    ) {
        self.modelContext = modelContext
        self.isPremium = isPremium
        self.defaults = defaults
        self.clock = clock
        self.actions = actions ?? TrackerActions(context: modelContext, now: clock)
        writer = LocalWriter(context: modelContext)
        now = clock()
        sort = defaults.string(forKey: Self.sortKey).flatMap(HomeSort.init) ?? .mostOverdue
        filter = defaults.string(forKey: Self.filterKey).flatMap(HomeFilter.init) ?? .all
        reload()
        // Delivered synchronously, so a wiped store is reread before SwiftUI can
        // draw a row whose model is gone.
        changes = NotificationCenter.default.publisher(for: .localDataDidChange).sink { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
    }

    func reload() {
        now = clock()
        do {
            trackerItems = try modelContext.fetch(TrackerStore.activeTrackers())
            categories = try modelContext.fetch(TrackerStore.liveCategories())
        } catch {
            trackerItems = []
            categories = []
            lastError = String(localized: "Your trackers couldn't be read. Close the app and open it again.")
            AnalyticsService.shared.trackError("fetch_home", error: error)
        }
    }

    // MARK: - Free Tier

    /// How many more trackers the plan allows, or nil for no limit.
    var room: Int? { FreeTierLimits.room(active: trackerItems.count, isPremium: isPremium()) }

    var canCreateTracker: Bool { room != 0 }

    // MARK: - The list

    /// Everything by category, whatever is being searched or filtered.
    var groups: [TrackerGroup] { TrackerGroup.groups(of: trackerItems, in: categories) }

    /// What Home shows: by category in the user's own order, or one list in the others.
    var sections: [TrackerGroup] {
        let items = arrangedItems
        guard sort != .manual else { return TrackerGroup.groups(of: items, in: categories) }
        return items.isEmpty ? [] : [TrackerGroup(category: nil, items: items)]
    }

    private var arrangedItems: [TrackerItem] {
        let byId = Dictionary(trackerItems.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return HomeList.arranged(entries, query: query, filter: filter, sort: sort, now: now).compactMap { byId[$0.id] }
    }

    private var entries: [HomeList.Entry] {
        let names = Dictionary(categories.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        return trackerItems.map {
            HomeList.Entry(
                id: $0.id, name: $0.name, categoryName: names[$0.categoryId] ?? "", sortOrder: $0.sortOrder,
                lastCompletedAt: $0.lastCompletedAt, intervalDays: $0.reminderIntervalDays
            )
        }
    }

    /// Dragging is possible only where the order is the user's and all of it is on screen.
    var canReorder: Bool {
        sort == .manual && filter == .all && query.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// Hidden while searching or filtering, when it would talk about rows not shown.
    var summary: String? {
        filter == .all && query.isEmpty ? HomeList.summary(of: entries, now: now) : nil
    }

    func category(of item: TrackerItem) -> TrackerCategory? {
        categories.first { $0.id == item.categoryId }
    }

    func tracker(id: UUID?) -> TrackerItem? {
        guard let id else { return nil }
        return trackerItems.first { $0.id == id } ?? (try? TrackerStore.tracker(id: id, in: modelContext))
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
            try writer.write("create_tracker") {
                try TrackerStore.createTrackers(new, isPremium: isPremium(), in: $0, now: clock())
            }
        } catch is TrackerLimitReached {
            return .limitReached
        } catch {
            lastError = LocalWriter.message(for: error)
            return .failed
        }
        lastError = nil
        for _ in new { AnalyticsService.shared.trackItemCreated() }
        return .created
    }

    /// A new tracker needs a category, and all of them can be deleted on another
    /// device.
    func restoreDefaultCategories() {
        save("restore_categories") { try DataSeeder.seedDefaultCategoriesIfNeeded(modelContext: $0) }
    }

    // MARK: - Change

    @discardableResult
    func logCompletion(for item: TrackerItem, completedAt: Date? = nil, notes: String? = nil) -> CompletionLog? {
        actions.log(item, at: completedAt, notes: notes)
    }

    @discardableResult
    func updateItem(
        _ item: TrackerItem,
        name: String,
        categoryId: UUID,
        reminderIntervalDays: Int?,
        iconName: String
    ) -> Bool {
        save("update_tracker") { _ in
            item.name = name
            item.categoryId = categoryId
            item.reminderIntervalDays = SyncPolicy.validInterval(reminderIntervalDays)
            item.iconName = iconName
            item.markEdited(now: clock())
        }
    }

    // MARK: - Reorder

    /// `source` and `destination` count within one category, as SwiftUI reports a drag.
    func move(in group: TrackerGroup, from source: IndexSet, to destination: Int) {
        guard canReorder else { return }
        save("reorder") { _ in
            TrackerStore.reorder(HomeList.moved(group.items, from: source, to: destination), now: clock())
        }
    }

    /// For VoiceOver, where nothing can be dragged. nil when there is nowhere to go.
    func moveAction(_ item: TrackerItem, in group: TrackerGroup, by step: Int) -> (() -> Void)? {
        guard canReorder, let index = group.items.firstIndex(where: { $0.id == item.id }),
              group.items.indices.contains(index + step) else { return nil }
        return { [weak self] in
            self?.move(in: group, from: IndexSet(integer: index), to: step > 0 ? index + step + 1 : index + step)
        }
    }

    // MARK: - Persistence

    @discardableResult
    private func save(_ label: String, _ change: (ModelContext) throws -> Void) -> Bool {
        do {
            try writer.write(label, change)
            lastError = nil
            return true
        } catch {
            lastError = LocalWriter.message(for: error)
            return false
        }
    }
}
