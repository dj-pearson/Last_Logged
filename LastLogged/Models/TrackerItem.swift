import Foundation
import SwiftData

@Model
final class TrackerItem {
    @Attribute(.unique) var id: UUID
    var name: String
    var categoryId: UUID
    var reminderIntervalDays: Int?
    /// Always the newest `completedAt` of this tracker's live logs.
    var lastCompletedAt: Date?
    var createdAt: Date
    var sortOrder: Int
    var iconName: String
    var isArchived: Bool
    var syncStatusRaw: Int = 1
    /// When the user last edited this row. Sent as `client_updated_at`.
    var updatedAt: Date
    /// Set instead of deleting the row, so other devices hear about it.
    var deletedAt: Date?

    init(
        id: UUID = UUID(),
        name: String,
        categoryId: UUID,
        reminderIntervalDays: Int? = nil,
        lastCompletedAt: Date? = nil,
        createdAt: Date = Date(),
        sortOrder: Int = 0,
        iconName: String = "checkmark.circle",
        isArchived: Bool = false,
        syncStatus: SyncStatus = .pending,
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.categoryId = categoryId
        self.reminderIntervalDays = reminderIntervalDays
        self.lastCompletedAt = lastCompletedAt
        self.createdAt = SyncDate.truncated(createdAt)
        self.sortOrder = sortOrder
        self.iconName = iconName
        self.isArchived = isArchived
        self.syncStatusRaw = syncStatus.rawValue
        self.updatedAt = SyncDate.truncated(updatedAt)
    }
}
