import Combine
import Foundation
import SwiftData

/// Every local change to trackers and history goes through here, whether it comes
/// from a screen, a notification action or the widget. Each change has to stamp an
/// edit time and mark the row unsent, and a second copy of that logic is how the
/// widget's logs once failed to reach the server.
enum TrackerStore {

    // MARK: - Reading

    static func activeTrackers() -> FetchDescriptor<TrackerItem> {
        FetchDescriptor(
            predicate: #Predicate { !$0.isArchived && $0.deletedAt == nil },
            sortBy: [SortDescriptor(\.sortOrder)]
        )
    }

    static func liveTrackers() -> FetchDescriptor<TrackerItem> {
        FetchDescriptor(
            predicate: #Predicate { $0.deletedAt == nil },
            sortBy: [SortDescriptor(\.sortOrder)]
        )
    }

    static func liveCategories() -> FetchDescriptor<TrackerCategory> {
        FetchDescriptor(
            predicate: #Predicate { $0.deletedAt == nil },
            sortBy: [SortDescriptor(\.sortOrder)]
        )
    }

    /// Newest first.
    static func liveLogs() -> FetchDescriptor<CompletionLog> {
        FetchDescriptor(
            predicate: #Predicate { $0.deletedAt == nil },
            sortBy: [SortDescriptor(\.completedAt, order: .reverse)]
        )
    }

    /// Newest first.
    static func liveLogs(for trackerId: UUID) -> FetchDescriptor<CompletionLog> {
        FetchDescriptor(
            predicate: #Predicate { $0.trackerItemId == trackerId && $0.deletedAt == nil },
            sortBy: [SortDescriptor(\.completedAt, order: .reverse)]
        )
    }

    static func tracker(id: UUID, in context: ModelContext) throws -> TrackerItem? {
        try context.fetch(
            FetchDescriptor(predicate: #Predicate<TrackerItem> { $0.id == id && $0.deletedAt == nil })
        ).first
    }

    // MARK: - Creating

    struct NewTracker: Sendable {
        var name: String
        var categoryId: UUID
        var reminderIntervalDays: Int?
        var iconName: String
    }

    /// Creates all of them or, when the plan has no room, none. Every way to add a
    /// tracker comes through here, so there is one place to get the limit right.
    @discardableResult
    static func createTrackers(
        _ new: [NewTracker], isPremium: Bool, in context: ModelContext, now: Date = Date()
    ) throws -> [TrackerItem] {
        try checkRoom(for: new.count, isPremium: isPremium, in: context)
        var lastOrder: [UUID: Int] = [:]
        for item in try context.fetch(activeTrackers()) {
            lastOrder[item.categoryId] = max(lastOrder[item.categoryId] ?? -1, item.sortOrder)
        }
        return new.map { new in
            let order = (lastOrder[new.categoryId] ?? -1) + 1
            lastOrder[new.categoryId] = order
            let item = TrackerItem(
                name: new.name,
                categoryId: new.categoryId,
                reminderIntervalDays: SyncPolicy.validInterval(new.reminderIntervalDays),
                sortOrder: order,
                iconName: new.iconName,
                updatedAt: now
            )
            context.insert(item)
            return item
        }
    }

    static func archive(_ item: TrackerItem, now: Date = Date()) {
        item.isArchived = true
        item.markEdited(now: now)
    }

    /// Brings a tracker back from the archive, where it doesn't count.
    static func restore(
        _ item: TrackerItem, isPremium: Bool, in context: ModelContext, now: Date = Date()
    ) throws {
        guard item.isArchived else { return }
        try checkRoom(for: 1, isPremium: isPremium, in: context)
        item.isArchived = false
        item.markEdited(now: now)
    }

    /// Puts a tracker back where it was a moment ago. It had its place then, so unlike
    /// `restore` this doesn't ask the plan for one.
    static func undoArchive(_ item: TrackerItem, now: Date = Date()) {
        item.isArchived = false
        item.markEdited(now: now)
    }

    /// Stores a new order for trackers of one category. Only the ones that moved count
    /// as edited.
    static func reorder(_ items: [TrackerItem], now: Date = Date()) {
        for (order, item) in items.enumerated() where item.sortOrder != order {
            item.sortOrder = order
            item.markEdited(now: now)
        }
    }

    private static func checkRoom(for count: Int, isPremium: Bool, in context: ModelContext) throws {
        let active = try context.fetchCount(activeTrackers())
        guard FreeTierLimits.allows(adding: count, active: active, isPremium: isPremium) else {
            throw TrackerLimitReached()
        }
    }

    // MARK: - Logging
    //
    // None of these count as an edit of the tracker. `lastCompletedAt` is worked out from
    // the logs, here and on the server. Sending the whole tracker along with a new date
    // would undo a rename, an archiving or a deletion made on another phone.

    @discardableResult
    static func logCompletion(
        for item: TrackerItem,
        at completedAt: Date = Date(),
        notes: String? = nil,
        in context: ModelContext,
        now: Date = Date()
    ) -> CompletionLog {
        let cleaned = notes.map(InputSanitizer.sanitizeNotes) ?? ""
        let log = CompletionLog(
            trackerItemId: item.id,
            completedAt: completedAt,
            notes: cleaned.isEmpty ? nil : cleaned,
            updatedAt: now
        )
        context.insert(log)
        if item.lastCompletedAt.map({ log.completedAt > $0 }) ?? true {
            item.lastCompletedAt = log.completedAt
        }
        return log
    }

    /// A log's contents, kept while its deletion can still be undone. The model may be
    /// gone from the store by then.
    struct LogRecord: Equatable, Sendable {
        let id: UUID
        let trackerItemId: UUID
        let completedAt: Date
        let notes: String?

        init(_ log: CompletionLog) {
            id = log.id
            trackerItemId = log.trackerItemId
            completedAt = log.completedAt
            notes = log.notes
        }
    }

    static func editLog(
        _ log: CompletionLog, completedAt: Date, notes: String?, in context: ModelContext, now: Date = Date()
    ) throws {
        let cleaned = notes.map(InputSanitizer.sanitizeNotes) ?? ""
        log.completedAt = SyncDate.truncated(completedAt)
        log.notes = cleaned.isEmpty ? nil : cleaned
        log.markEdited(now: now)
        try refreshLastCompleted(of: log.trackerItemId, in: context)
    }

    /// Undoes `deleteLog`. The id stays the same, so other devices get one log back and
    /// not a second one.
    static func restoreLog(_ record: LogRecord, in context: ModelContext, now: Date = Date()) throws {
        if let log = try context.fetch(CompletionLog.withIds([record.id])).first {
            log.deletedAt = nil
            log.markEdited(now: now)
        } else {
            context.insert(CompletionLog(
                id: record.id, trackerItemId: record.trackerItemId,
                completedAt: record.completedAt, notes: record.notes, updatedAt: now
            ))
        }
        try refreshLastCompleted(of: record.trackerItemId, in: context)
    }

    /// The newest remaining log decides, never the one that was just touched.
    static func refreshLastCompleted(of trackerId: UUID, in context: ModelContext) throws {
        guard let item = try tracker(id: trackerId, in: context) else { return }
        let newest = try context.fetch(liveLogs(for: trackerId)).map(\.completedAt).max()
        guard newest != item.lastCompletedAt else { return }
        item.lastCompletedAt = newest
    }

    /// Also how undoing a log works.
    static func deleteLog(_ log: CompletionLog, in context: ModelContext, now: Date = Date()) throws {
        let trackerId = log.trackerItemId
        let logId = log.id
        try remove(log, in: context, now: now)
        guard let item = try tracker(id: trackerId, in: context) else { return }
        let newest = try context.fetch(liveLogs(for: trackerId)).first { $0.id != logId }
        item.lastCompletedAt = newest?.completedAt
    }

    // MARK: - Categories

    enum CategoryProblem: Error, Equatable, LocalizedError {
        case emptyName
        case nameTaken
        /// Every tracker needs a category, so one always stays.
        case lastOne

        var errorDescription: String? {
            switch self {
            case .emptyName: return String(localized: "Give the category a name.")
            case .nameTaken: return String(localized: "You already have a category with this name.")
            case .lastOne: return String(localized: "Trackers need a category, so the last one can't be deleted.")
            }
        }
    }

    @discardableResult
    static func createCategory(
        name: String, iconName: String, colorHex: String, in context: ModelContext, now: Date = Date()
    ) throws -> TrackerCategory {
        let existing = try context.fetch(liveCategories())
        let category = TrackerCategory(
            name: try availableName(name, among: existing),
            iconName: iconName,
            colorHex: colorHex,
            sortOrder: (existing.map(\.sortOrder).max() ?? -1) + 1,
            updatedAt: now
        )
        context.insert(category)
        return category
    }

    static func updateCategory(
        _ category: TrackerCategory, name: String, iconName: String, colorHex: String,
        in context: ModelContext, now: Date = Date()
    ) throws {
        let others = try context.fetch(liveCategories()).filter { $0.id != category.id }
        category.name = try availableName(name, among: others)
        category.iconName = iconName
        category.colorHex = colorHex
        category.markEdited(now: now)
    }

    /// Two categories with one name would be folded together by the next first sync.
    private static func availableName(_ name: String, among others: [TrackerCategory]) throws -> String {
        let name = InputSanitizer.sanitizeCategoryName(name)
        guard !name.isEmpty else { throw CategoryProblem.emptyName }
        let key = CategoryMerge.key(for: name)
        guard !others.contains(where: { CategoryMerge.key(for: $0.name) == key }) else {
            throw CategoryProblem.nameTaken
        }
        return name
    }

    /// Trackers in it, archived ones included, move to `replacement` first.
    static func deleteCategory(
        _ category: TrackerCategory, movingTrackersTo replacement: TrackerCategory?,
        in context: ModelContext, now: Date = Date()
    ) throws {
        let id = category.id
        guard let replacement, replacement.id != id else { throw CategoryProblem.lastOne }
        for item in try context.fetch(trackers(inCategory: id)) {
            item.categoryId = replacement.id
            item.markEdited(now: now)
        }
        try remove(category, in: context, now: now)
    }

    /// Archived ones too.
    static func trackers(inCategory id: UUID) -> FetchDescriptor<TrackerItem> {
        FetchDescriptor(predicate: #Predicate { $0.categoryId == id && $0.deletedAt == nil })
    }

    static func reorderCategories(_ categories: [TrackerCategory], now: Date = Date()) {
        for (order, category) in categories.enumerated() where category.sortOrder != order {
            category.sortOrder = order
            category.markEdited(now: now)
        }
    }

    // MARK: - Deleting

    /// Deletes a tracker and its history.
    static func deleteTracker(_ item: TrackerItem, in context: ModelContext, now: Date = Date()) throws {
        for log in try context.fetch(liveLogs(for: item.id)) {
            try remove(log, in: context, now: now)
        }
        try remove(item, in: context, now: now)
    }

    /// Deletes everything the user has, on every device of theirs, and leaves the
    /// default categories so a new tracker can still be added.
    static func deleteEverything(in context: ModelContext, now: Date = Date()) throws {
        for log in try context.fetch(liveLogs()) { try remove(log, in: context, now: now) }
        for item in try context.fetch(liveTrackers()) { try remove(item, in: context, now: now) }
        for category in try context.fetch(liveCategories()) { try remove(category, in: context, now: now) }
        DataSeeder.insertDefaultCategories(in: context, now: now)
    }

    /// With an account, a deletion has to be sent, so the row stays as a tombstone
    /// until the server has it. Without one there is nobody to tell.
    private static func remove<Model: SyncableModel>(
        _ model: Model, in context: ModelContext, now: Date
    ) throws {
        guard try SyncState.existing(in: context)?.ownerAuthId != nil else {
            context.delete(model)
            return
        }
        model.markEdited(now: now)
        model.deletedAt = model.updatedAt
    }

    // MARK: - Housekeeping

    /// Changes not yet accepted by the server.
    static func unsentCount(in context: ModelContext) throws -> Int {
        try context.fetchCount(TrackerItem.notSynced())
            + context.fetchCount(CompletionLog.notSynced())
            + context.fetchCount(TrackerCategory.notSynced())
    }

    /// Changes the server refused. Sending them again fails the same way.
    static func refusedCount(in context: ModelContext) throws -> Int {
        try context.fetchCount(TrackerItem.withStatus(.rejected))
            + context.fetchCount(CompletionLog.withStatus(.rejected))
            + context.fetchCount(TrackerCategory.withStatus(.rejected))
    }

    /// Queues refused changes to be sent again, for when the reason may have gone
    /// away: a limit raised, a fix on the server.
    static func retryRefused(in context: ModelContext) throws {
        try retry(TrackerItem.self, in: context)
        try retry(CompletionLog.self, in: context)
        try retry(TrackerCategory.self, in: context)
        if context.hasChanges { try context.save() }
    }

    private static func retry<Model: SyncableModel>(_: Model.Type, in context: ModelContext) throws {
        for model in try context.fetch(Model.withStatus(.rejected)) { model.syncStatus = .pending }
    }

    /// Gives up on refused changes. Each refused row is put away here, and the next
    /// sync reads the whole account again, so whatever the server has of them comes
    /// back as the server has it. Rows the server never had stay gone.
    static func discardRefused(in context: ModelContext) throws {
        let found = try discard(TrackerItem.self, in: context)
            + discard(CompletionLog.self, in: context)
            + discard(TrackerCategory.self, in: context)
        guard found > 0 else { return }
        if let state = try SyncState.existing(in: context) {
            state.categoryCursor = nil
            state.trackerCursor = nil
            state.logCursor = nil
        }
        try context.save()
    }

    /// A tombstone the server needn't hear about. Screens may still hold the object,
    /// so it stays until the next launch.
    private static func discard<Model: SyncableModel>(_: Model.Type, in context: ModelContext) throws -> Int {
        let refused = try context.fetch(Model.withStatus(.rejected))
        for model in refused {
            model.deletedAt = model.deletedAt ?? Date()
            model.syncStatus = .synced
        }
        return refused.count
    }

    /// Run at launch, before any screen holds a model: drops tombstones the server
    /// already has, and gives refused rows one more chance.
    static func tidyAtLaunch(in context: ModelContext) throws {
        try tidy(TrackerItem.self, in: context)
        try tidy(CompletionLog.self, in: context)
        try tidy(TrackerCategory.self, in: context)
        if context.hasChanges { try context.save() }
    }

    private static func tidy<Model: SyncableModel>(_: Model.Type, in context: ModelContext) throws {
        for model in try context.fetch(Model.finishedTombstones()) { context.delete(model) }
        try retry(Model.self, in: context)
    }

    /// Removes every local row, including the owner and cursors, without telling
    /// the server. Used when an account leaves this device.
    static func wipe(in context: ModelContext) throws {
        for log in try context.fetch(FetchDescriptor<CompletionLog>()) { context.delete(log) }
        for item in try context.fetch(FetchDescriptor<TrackerItem>()) { context.delete(item) }
        for category in try context.fetch(FetchDescriptor<TrackerCategory>()) { context.delete(category) }
        for state in try context.fetch(FetchDescriptor<SyncState>()) { context.delete(state) }
        DataSeeder.insertDefaultCategories(in: context)
        try context.save()
    }
}

extension Notification.Name {
    /// Posted on the main thread after stored rows change, whoever changed them: a
    /// screen, a sync, a sign-out, a reminder or the widget. Home, the detail screen
    /// and the reminder schedule all follow it.
    static let localDataDidChange = Notification.Name("LastLogged.localDataDidChange")
}

extension NotificationCenter {
    /// Runs `action` on the main thread after every `.localDataDidChange`.
    ///
    /// Announced on the main thread, the change is handled at once, so a wiped store
    /// is reread before SwiftUI can draw a row whose model is gone. Announced from
    /// anywhere else, it waits for the main run loop rather than running off it.
    func localDataChanges(_ action: @escaping @MainActor @Sendable () -> Void) -> AnyCancellable {
        let changes = publisher(for: .localDataDidChange)
        return changes.filter { _ in Thread.isMainThread }
            .merge(with: changes.filter { _ in !Thread.isMainThread }.receive(on: RunLoop.main))
            .sink { _ in MainActor.assumeIsolated { action() } }
    }
}
