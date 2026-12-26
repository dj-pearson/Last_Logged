import Foundation
import SwiftData

/// What the three synced models have in common.
protocol SyncableModel: PersistentModel {
    associatedtype Row: SyncRow

    /// Only sync changes it, when the server says the id is another account's.
    var id: UUID { get set }
    var syncStatusRaw: Int { get set }
    var updatedAt: Date { get set }
    var deletedAt: Date? { get set }

    static func make(from row: Row) -> Self
    func apply(_ row: Row)
    func row(userId: UUID) -> Row

    // Written out per model because `#Predicate` can't be generic over a protocol.
    static func withIds(_ ids: [UUID]) -> FetchDescriptor<Self>
    static func withStatus(_ status: SyncStatus) -> FetchDescriptor<Self>
    static func notSynced() -> FetchDescriptor<Self>
    static func finishedTombstones() -> FetchDescriptor<Self>
}

extension SyncableModel {
    var syncStatus: SyncStatus {
        get { SyncStatus(rawValue: syncStatusRaw) ?? .pending }
        set { syncStatusRaw = newValue.rawValue }
    }

    /// Call after any change the user makes to the row.
    func markEdited(now: Date = Date()) {
        updatedAt = EditClock.next(after: updatedAt, now: now)
        syncStatus = .pending
    }
}

extension TrackerItem: SyncableModel {
    static func make(from row: TrackerRow) -> TrackerItem {
        let item = TrackerItem(id: row.id, name: row.name, categoryId: row.categoryId)
        item.apply(row)
        return item
    }

    func apply(_ row: TrackerRow) {
        name = row.name
        categoryId = row.categoryId
        reminderIntervalDays = row.reminderIntervalDays
        lastCompletedAt = row.lastCompletedAt
        createdAt = row.createdAt
        sortOrder = row.sortOrder
        iconName = row.iconName
        isArchived = row.isArchived
        deletedAt = row.deletedAt
        updatedAt = row.clientUpdatedAt
        syncStatus = .synced
    }

    func row(userId: UUID) -> TrackerRow {
        TrackerRow(
            id: id, userId: userId, name: name, categoryId: categoryId,
            reminderIntervalDays: SyncPolicy.validInterval(reminderIntervalDays),
            lastCompletedAt: lastCompletedAt, createdAt: createdAt, sortOrder: sortOrder,
            iconName: iconName, isArchived: isArchived, clientUpdatedAt: updatedAt,
            updatedAt: nil, deletedAt: deletedAt
        )
    }

    static func withIds(_ ids: [UUID]) -> FetchDescriptor<TrackerItem> {
        FetchDescriptor(predicate: #Predicate { ids.contains($0.id) })
    }

    static func withStatus(_ status: SyncStatus) -> FetchDescriptor<TrackerItem> {
        let raw = status.rawValue
        return FetchDescriptor(predicate: #Predicate { $0.syncStatusRaw == raw })
    }

    static func notSynced() -> FetchDescriptor<TrackerItem> {
        FetchDescriptor(predicate: #Predicate { $0.syncStatusRaw != 0 })
    }

    static func finishedTombstones() -> FetchDescriptor<TrackerItem> {
        FetchDescriptor(predicate: #Predicate { $0.deletedAt != nil && $0.syncStatusRaw == 0 })
    }
}

extension CompletionLog: SyncableModel {
    static func make(from row: LogRow) -> CompletionLog {
        let log = CompletionLog(id: row.id, trackerItemId: row.trackerItemId)
        log.apply(row)
        return log
    }

    func apply(_ row: LogRow) {
        trackerItemId = row.trackerItemId
        completedAt = row.completedAt
        notes = row.notes
        deletedAt = row.deletedAt
        updatedAt = row.clientUpdatedAt
        syncStatus = .synced
    }

    func row(userId: UUID) -> LogRow {
        LogRow(
            id: id, userId: userId, trackerItemId: trackerItemId, completedAt: completedAt,
            notes: notes, clientUpdatedAt: updatedAt, updatedAt: nil, deletedAt: deletedAt
        )
    }

    /// Deleted ones too.
    static func all(for trackerId: UUID) -> FetchDescriptor<CompletionLog> {
        FetchDescriptor(predicate: #Predicate { $0.trackerItemId == trackerId })
    }

    static func withIds(_ ids: [UUID]) -> FetchDescriptor<CompletionLog> {
        FetchDescriptor(predicate: #Predicate { ids.contains($0.id) })
    }

    static func withStatus(_ status: SyncStatus) -> FetchDescriptor<CompletionLog> {
        let raw = status.rawValue
        return FetchDescriptor(predicate: #Predicate { $0.syncStatusRaw == raw })
    }

    static func notSynced() -> FetchDescriptor<CompletionLog> {
        FetchDescriptor(predicate: #Predicate { $0.syncStatusRaw != 0 })
    }

    static func finishedTombstones() -> FetchDescriptor<CompletionLog> {
        FetchDescriptor(predicate: #Predicate { $0.deletedAt != nil && $0.syncStatusRaw == 0 })
    }
}

extension TrackerCategory: SyncableModel {
    static func make(from row: CategoryRow) -> TrackerCategory {
        let category = TrackerCategory(
            id: row.id, name: row.name, iconName: row.iconName, colorHex: row.colorHex
        )
        category.apply(row)
        return category
    }

    func apply(_ row: CategoryRow) {
        name = row.name
        iconName = row.iconName
        colorHex = row.colorHex
        sortOrder = row.sortOrder
        isDefault = row.isDefault
        deletedAt = row.deletedAt
        updatedAt = row.clientUpdatedAt
        syncStatus = .synced
    }

    func row(userId: UUID) -> CategoryRow {
        CategoryRow(
            id: id, userId: userId, name: name, iconName: iconName, colorHex: colorHex,
            sortOrder: sortOrder, isDefault: isDefault, clientUpdatedAt: updatedAt,
            updatedAt: nil, deletedAt: deletedAt
        )
    }

    static func withIds(_ ids: [UUID]) -> FetchDescriptor<TrackerCategory> {
        FetchDescriptor(predicate: #Predicate { ids.contains($0.id) })
    }

    static func withStatus(_ status: SyncStatus) -> FetchDescriptor<TrackerCategory> {
        let raw = status.rawValue
        return FetchDescriptor(predicate: #Predicate { $0.syncStatusRaw == raw })
    }

    static func notSynced() -> FetchDescriptor<TrackerCategory> {
        FetchDescriptor(predicate: #Predicate { $0.syncStatusRaw != 0 })
    }

    static func finishedTombstones() -> FetchDescriptor<TrackerCategory> {
        FetchDescriptor(predicate: #Predicate { $0.deletedAt != nil && $0.syncStatusRaw == 0 })
    }
}
