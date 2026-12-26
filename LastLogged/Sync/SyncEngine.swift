import Foundation
import SwiftData

/// One sync pass: pull, reconcile, push, then move the cursor.
///
/// It works in the main context so that screens and sync never hold two versions
/// of the same row. Pages are small and every network call is awaited, so the
/// main thread is only busy while a page is being applied.
@MainActor
final class SyncEngine {
    struct Report: Equatable, Sendable {
        var pulled = 0
        var pushed = 0
        /// Rows the server refused, with its reasons.
        var rejections: [String] = []
        /// Trackers that had to take a new id, old to new.
        var newTrackerIds: [UUID: UUID] = [:]
    }

    private let context: ModelContext
    private let backend: any SyncBackend
    private let retry: RetryPolicy

    init(context: ModelContext, backend: any SyncBackend, retry: RetryPolicy = RetryPolicy()) {
        self.context = context
        self.backend = backend
        self.retry = retry
    }

    /// - Parameters:
    ///   - authId: the signed-in account. The pass stops if the local data
    ///     belongs to someone else.
    ///   - userId: that account's `public.users.id`, written to every row.
    func run(authId: UUID, userId: UUID) async throws -> Report {
        let state = try ownedState(authId)
        let isFirstPass = state.needsFullPull
        // The stored cursors stay as they are until the pass has succeeded, so a full
        // pull that fails halfway starts over.
        let isResync = SyncPolicy.needsFullResync(lastSyncedAt: state.lastSyncedAt, now: Date())
        let start: (Date?, Date?, Date?) = isResync
            ? (nil, nil, nil) : (state.categoryCursor, state.trackerCursor, state.logCursor)
        var report = Report()

        let categories = try await pull(TrackerCategory.self, since: start.0, authId: authId, userId: userId)
        let trackers = try await pull(TrackerItem.self, since: start.1, authId: authId, userId: userId)
        let logs = try await pull(CompletionLog.self, since: start.2, authId: authId, userId: userId)
        report.pulled = categories.ids.count + trackers.ids.count + logs.ids.count

        if isResync {
            try dropForgottenRows(
                categoryIds: categories.ids, trackerIds: trackers.ids, logIds: logs.ids
            )
        }
        try mergeDuplicateCategories(remoteIds: categories.ids, isFirstPass: isFirstPass)
        if isFirstPass {
            try dropRepeatedStarters(remoteIds: trackers.ids)
        }
        try refreshLastCompleted(trackerIds: trackers.ids.union(logs.trackerIds))
        try context.save()

        try await push(TrackerCategory.self, authId: authId, userId: userId, into: &report)
        try await push(TrackerItem.self, authId: authId, userId: userId, into: &report)
        try await push(CompletionLog.self, authId: authId, userId: userId, into: &report)

        // Only now is it safe to say everything up to here has been handled.
        let finished = try ownedState(authId)
        finished.categoryCursor = SyncPolicy.advancedCursor(start.0, seen: categories.newest)
        finished.trackerCursor = SyncPolicy.advancedCursor(start.1, seen: trackers.newest)
        finished.logCursor = SyncPolicy.advancedCursor(start.2, seen: logs.newest)
        finished.lastSyncedAt = Date()
        try context.save()
        return report
    }

    /// Checked again after every await, because the user can sign out meanwhile.
    private func ownedState(_ authId: UUID) throws -> SyncState {
        try Task.checkCancellation()
        guard let state = try SyncState.existing(in: context), state.ownerAuthId == authId else {
            throw SyncFailure.cancelled
        }
        return state
    }

    // MARK: - Pull

    private struct Pulled {
        var ids: Set<UUID> = []
        var trackerIds: Set<UUID> = []
        var newest: Date?
    }

    private func pull<Model: SyncableModel>(
        _: Model.Type, since cursor: Date?, authId: UUID, userId: UUID
    ) async throws -> Pulled {
        var result = Pulled()
        var position = SyncPolicy.pullStart(cursor: cursor)
        let backend = backend

        while true {
            let from = position
            let rows = try await retry.run {
                try await backend.pull(
                    Model.Row.self, userId: userId, from: from, limit: SyncPolicy.pullPageSize
                )
            }
            _ = try ownedState(authId)
            try apply(rows, to: Model.self)
            // Saved before the cursor moves. If the pass fails later, the same
            // rows come down again and change nothing.
            try context.save()

            for row in rows {
                result.ids.insert(row.id)
                if let log = row as? LogRow { result.trackerIds.insert(log.trackerItemId) }
                result.newest = SyncPolicy.advancedCursor(result.newest, seen: row.updatedAt?.date)
            }
            guard rows.count >= SyncPolicy.pullPageSize, let last = rows.last, let stamp = last.updatedAt else {
                return result
            }
            position = .after(stamp, id: last.id)
        }
    }

    private func apply<Model: SyncableModel>(_ rows: [Model.Row], to _: Model.Type) throws {
        guard !rows.isEmpty else { return }
        let local = try context.fetch(Model.withIds(rows.map(\.id)))
        let byId = Dictionary(local.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        for row in rows {
            guard let model = byId[row.id] else {
                // A tombstone for something this device never had is not news.
                if row.deletedAt == nil { context.insert(Model.make(from: row)) }
                continue
            }
            let keepLocal = SyncPolicy.keepsLocalRow(
                hasUnsentEdit: model.syncStatus != .synced,
                localEdit: model.updatedAt,
                remoteEdit: row.clientUpdatedAt
            )
            if !keepLocal { model.apply(row) }
        }
    }

    // MARK: - Reconcile

    /// After a full pull, a synced row the server didn't send was deleted elsewhere so
    /// long ago that the server has forgotten it. Unsent changes stay, and are moved off
    /// anything that is gone.
    private func dropForgottenRows(categoryIds: Set<UUID>, trackerIds: Set<UUID>, logIds: Set<UUID>) throws {
        try dropForgotten(TrackerCategory.self, except: categoryIds)
        try dropForgotten(TrackerItem.self, except: trackerIds)
        try dropForgotten(CompletionLog.self, except: logIds)

        let liveTrackers = try context.fetch(TrackerStore.liveTrackers())
        let trackersLeft = Set(liveTrackers.map(\.id))
        // The server refuses a log without its tracker, and nobody could see it here.
        for log in try context.fetch(TrackerStore.liveLogs())
        where !trackersLeft.contains(log.trackerItemId) && !trackerIds.contains(log.trackerItemId) {
            discard(log, isKnownToServer: false)
        }

        var categories = try context.fetch(TrackerStore.liveCategories())
        let categoriesLeft = Set(categories.map(\.id))
        let homeless = liveTrackers.filter {
            !categoriesLeft.contains($0.categoryId) && !categoryIds.contains($0.categoryId)
        }
        guard !homeless.isEmpty else { return }
        if categories.isEmpty {
            DataSeeder.insertDefaultCategories(in: context)
            categories = try context.fetch(TrackerStore.liveCategories())
        }
        for tracker in homeless {
            tracker.categoryId = categories[0].id
            tracker.markEdited()
        }
    }

    private func dropForgotten<Model: SyncableModel>(_: Model.Type, except ids: Set<UUID>) throws {
        // An unsent deletion of something the server doesn't have is already done.
        for model in try context.fetch(Model.notSynced()) where model.deletedAt != nil && !ids.contains(model.id) {
            model.syncStatus = .synced
        }
        for model in try context.fetch(Model.withStatus(.synced))
        where model.deletedAt == nil && !ids.contains(model.id) {
            discard(model, isKnownToServer: false)
        }
    }

    private func mergeDuplicateCategories(remoteIds: Set<UUID>, isFirstPass: Bool) throws {
        let categories = try context.fetch(TrackerStore.liveCategories())
        let replacements = CategoryMerge.replacements(for: categories.map {
            CategoryMerge.Candidate(
                id: $0.id, name: $0.name, isDefault: $0.isDefault,
                isRemote: !isFirstPass || remoteIds.contains($0.id)
            )
        })
        guard !replacements.isEmpty else { return }

        for tracker in try context.fetch(FetchDescriptor<TrackerItem>()) {
            guard let replacement = replacements[tracker.categoryId] else { continue }
            tracker.categoryId = replacement
            tracker.markEdited()
        }
        for category in categories where replacements[category.id] != nil {
            discard(category, isKnownToServer: !isFirstPass || remoteIds.contains(category.id))
        }
    }

    /// Drops onboarding's suggestions that the account already tracks. Anything the
    /// user has logged against, or that the account doesn't have, stays.
    private func dropRepeatedStarters(remoteIds: Set<UUID>) throws {
        let trackers = try context.fetch(TrackerStore.liveTrackers())
        let taken = Set(trackers.filter { remoteIds.contains($0.id) }.map(StarterKey.init))
        guard !taken.isEmpty else { return }

        let categoryNames = Dictionary(
            try context.fetch(TrackerStore.liveCategories()).map { ($0.id, $0.name) },
            uniquingKeysWith: { first, _ in first }
        )
        for tracker in trackers where !remoteIds.contains(tracker.id) && taken.contains(StarterKey(tracker)) {
            let starters = CategoryTemplates.templates(for: categoryNames[tracker.categoryId] ?? "")
            guard starters.contains(where: { $0.name == tracker.name }),
                  try context.fetchCount(TrackerStore.liveLogs(for: tracker.id)) == 0 else { continue }
            discard(tracker, isKnownToServer: false)
        }
    }

    private struct StarterKey: Hashable {
        let name: String
        let categoryId: UUID

        init(_ tracker: TrackerItem) {
            name = CategoryMerge.key(for: tracker.name)
            categoryId = tracker.categoryId
        }
    }

    /// Leaves the row in place as a finished tombstone when the server never knew
    /// it. Screens may still hold the object; it is purged at the next launch.
    private func discard<Model: SyncableModel>(_ model: Model, isKnownToServer: Bool) {
        model.markEdited()
        model.deletedAt = model.updatedAt
        if !isKnownToServer { model.syncStatus = .synced }
    }

    /// Two devices can each log the same tracker, and only one tracker row wins.
    /// The logs all survive, so the date is worked out from them. The server does the
    /// same, so there is nothing to send. A tracker with no log rows at all keeps the
    /// server's date: early Android versions sent it without the logs behind it.
    ///
    /// One fetch for all of them: a first pass can bring hundreds of trackers, and
    /// this runs on the main thread.
    func refreshLastCompleted(trackerIds: Set<UUID>) throws {
        guard !trackerIds.isEmpty else { return }
        let ids = Array(trackerIds)
        var logs = FetchDescriptor<CompletionLog>(predicate: #Predicate { ids.contains($0.trackerItemId) })
        logs.propertiesToFetch = [\.trackerItemId, \.completedAt, \.deletedAt]
        var newest: [UUID: Date] = [:]
        var hasLogs: Set<UUID> = []
        for log in try context.fetch(logs) {
            hasLogs.insert(log.trackerItemId)
            guard log.deletedAt == nil else { continue }
            newest[log.trackerItemId] = max(newest[log.trackerItemId] ?? log.completedAt, log.completedAt)
        }
        for tracker in try context.fetch(TrackerItem.withIds(ids)) where tracker.deletedAt == nil {
            let date = newest[tracker.id]
            guard !SyncPolicy.isSameMoment(date, tracker.lastCompletedAt) else { continue }
            if date == nil, !hasLogs.contains(tracker.id) { continue }
            tracker.lastCompletedAt = date
        }
    }

    // MARK: - Push

    private func push<Model: SyncableModel>(
        _: Model.Type, authId: UUID, userId: UUID, into report: inout Report
    ) async throws {
        let pending = try context.fetch(Model.withStatus(.pending)).map {
            Outgoing(model: $0, row: $0.row(userId: userId))
        }
        for start in stride(from: 0, to: pending.count, by: SyncPolicy.pushBatchSize) {
            let batch = pending[start..<min(start + SyncPolicy.pushBatchSize, pending.count)]
            try await send(batch, authId: authId, userId: userId, into: &report)
        }
    }

    private struct Outgoing<Model: SyncableModel> {
        let model: Model
        let row: Model.Row
    }

    private func send<Model: SyncableModel>(
        _ batch: ArraySlice<Outgoing<Model>>, authId: UUID, userId: UUID,
        mayTakeNewId: Bool = true, into report: inout Report
    ) async throws {
        let rows = batch.map(\.row)
        let backend = backend
        do {
            try await retry.run { try await backend.push(rows) }
            _ = try ownedState(authId)
            finish(batch, as: .synced)
            report.pushed += rows.count
            try context.save()
        } catch SyncFailure.rowRejected(let reason) {
            _ = try ownedState(authId)
            guard batch.count > 1 else {
                if reason == SyncFailure.ownedElsewhere, mayTakeNewId, let entry = batch.first,
                   try tookNewId(entry, authId: authId, into: &report) {
                    try context.save()
                    guard entry.model.syncStatus == .pending else { return }
                    let again = Outgoing(model: entry.model, row: entry.model.row(userId: userId))
                    try await send([again][...], authId: authId, userId: userId, mayTakeNewId: false, into: &report)
                    return
                }
                finish(batch, as: .rejected)
                report.rejections.append("\(Model.Row.table.rawValue): \(reason)")
                try context.save()
                return
            }
            // One bad row fails the whole request. Halve it until that row is alone,
            // so the others still get through.
            let middle = batch.startIndex + batch.count / 2
            try await send(batch[..<middle], authId: authId, userId: userId, into: &report)
            try await send(batch[middle...], authId: authId, userId: userId, into: &report)
        }
    }

    /// The id belongs to another account. That happens to a row imported from that
    /// account's file before anyone signed in here: the import kept the file's ids,
    /// because the file might be this account's own backup.
    ///
    /// The row is not this account's on the server, so it can take a new id without
    /// doubling anything up there. It takes the id an import into this account would
    /// give it, so importing the same file again adds nothing. Returns false when the
    /// row stays refused.
    private func tookNewId<Model: SyncableModel>(
        _ entry: Outgoing<Model>, authId: UUID, into report: inout Report
    ) throws -> Bool {
        let model = entry.model
        guard SyncPolicy.isUnchanged(sentEdit: entry.row.clientUpdatedAt, currentEdit: model.updatedAt) else {
            return false
        }
        // Deleting something this account never had needs nobody's agreement.
        if model.deletedAt != nil {
            model.syncStatus = .synced
            return true
        }
        let oldId = model.id
        let newId = ExportDocument.importedId(oldId, owner: authId)
        let existing = try context.fetch(Model.withIds([newId])).first
        let target = existing?.id ?? newId

        switch model {
        case is TrackerCategory:
            let trackers = FetchDescriptor<TrackerItem>(predicate: #Predicate { $0.categoryId == oldId })
            for tracker in try context.fetch(trackers) {
                tracker.categoryId = target
                tracker.markEdited()
            }
        case is TrackerItem:
            for log in try context.fetch(CompletionLog.all(for: oldId)) {
                log.trackerItemId = target
                log.markEdited()
            }
            report.newTrackerIds[oldId] = target
        default:
            break
        }

        if existing != nil {
            // Imported twice, once before signing in and once after.
            discard(model, isKnownToServer: false)
        } else {
            model.id = newId
            model.markEdited()
        }
        return true
    }

    /// Skips rows edited while the request was in flight; they stay pending.
    private func finish<Model: SyncableModel>(_ batch: ArraySlice<Outgoing<Model>>, as status: SyncStatus) {
        for entry in batch where SyncPolicy.isUnchanged(
            sentEdit: entry.row.clientUpdatedAt, currentEdit: entry.model.updatedAt
        ) {
            entry.model.syncStatus = status
        }
    }
}
