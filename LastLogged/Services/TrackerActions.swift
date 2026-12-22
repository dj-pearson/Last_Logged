import Foundation
import SwiftData

/// What can be done to a tracker from Home, its own page, a menu or a keyboard, with
/// the message and the Undo that go with each.
@MainActor
final class TrackerActions {
    let toasts: ToastCenter
    private let writer: LocalWriter
    private let activities: LiveActivityManager
    private let now: () -> Date

    init(
        context: ModelContext,
        toasts: ToastCenter = ToastCenter(),
        activities: LiveActivityManager = .shared,
        now: @escaping () -> Date = { Date() },
        didChange: @escaping () -> Void = { SupabaseService.shared.localDataChanged() }
    ) {
        self.toasts = toasts
        self.activities = activities
        self.now = now
        writer = LocalWriter(context: context, didChange: didChange)
    }

    // MARK: - Logs

    @discardableResult
    func log(_ item: TrackerItem, at completedAt: Date? = nil, notes: String? = nil) -> CompletionLog? {
        let trackerId = item.id
        guard let (log, total) = attempt("log", { context in
            let log = TrackerStore.logCompletion(for: item, at: completedAt ?? now(), notes: notes, in: context, now: now())
            return (log, try context.fetchCount(TrackerStore.liveLogs(for: trackerId)))
        }) else { return nil }
        AnalyticsService.shared.trackItemLogged()

        let record = TrackerStore.LogRecord(log)
        let undo = { [weak self] in
            guard let self else { return }
            delete(record)
            Task { await self.activities.logWasUndone(record.id) }
        }
        if Milestone.reached(by: total) != nil {
            toasts.show(String(localized: "Logged! That makes \(total) times."), kind: .milestone, undo: undo)
        } else {
            toasts.show(String(localized: "Logged \(item.name)"), undo: undo)
        }
        // The lock screen says "just now", so it's no place for an older date.
        if completedAt == nil { Task { await activities.show(tracker: item, log: log) } }
        return log
    }

    @discardableResult
    func edit(_ log: CompletionLog, completedAt: Date, notes: String?) -> Bool {
        attempt("edit_log") {
            try TrackerStore.editLog(log, completedAt: completedAt, notes: notes, in: $0, now: now())
        } != nil
    }

    func delete(_ log: CompletionLog) {
        let record = TrackerStore.LogRecord(log)
        guard delete(record) else { return }
        toasts.show(String(localized: "Entry deleted")) { [weak self] in
            self?.attempt("restore_log") { try TrackerStore.restoreLog(record, in: $0, now: self?.now() ?? Date()) }
        }
    }

    /// By id: signing out or a sync may have taken the model itself away.
    @discardableResult
    private func delete(_ record: TrackerStore.LogRecord) -> Bool {
        attempt("delete_log") { context in
            guard let log = try context.fetch(CompletionLog.withIds([record.id])).first, log.deletedAt == nil else { return }
            try TrackerStore.deleteLog(log, in: context, now: now())
        } != nil
    }

    // MARK: - Trackers

    func archive(_ item: TrackerItem) {
        let id = item.id, name = item.name
        guard attempt("archive", { _ in TrackerStore.archive(item, now: now()) }) != nil else { return }
        toasts.show(String(localized: "Archived \(name)")) { [weak self] in
            self?.attempt("undo_archive") { context in
                guard let item = try TrackerStore.tracker(id: id, in: context) else { return }
                TrackerStore.undoArchive(item, now: self?.now() ?? Date())
            }
        }
    }

    /// Asked about first, and can't be undone.
    @discardableResult
    func deletePermanently(_ item: TrackerItem) -> Bool {
        let name = item.name
        guard attempt("delete_tracker", { try TrackerStore.deleteTracker(item, in: $0, now: now()) }) != nil else {
            return false
        }
        toasts.show(String(localized: "Deleted \(name)"))
        return true
    }

    // MARK: - Failing out loud

    @discardableResult
    private func attempt<Result>(_ label: String, _ change: (ModelContext) throws -> Result) -> Result? {
        do {
            return try writer.write(label, change)
        } catch {
            toasts.show(LocalWriter.message(for: error), kind: .failure)
            return nil
        }
    }
}
