import Foundation
import SwiftData

@Model
final class TrackerCategory {
    @Attribute(.unique) var id: UUID
    var name: String
    var iconName: String
    var colorHex: String
    var sortOrder: Int
    var isDefault: Bool
    var syncStatusRaw: Int = 1
    var updatedAt: Date = Date(timeIntervalSince1970: 0)
    var deletedAt: Date?

    init(
        id: UUID = UUID(),
        name: String,
        iconName: String,
        colorHex: String,
        sortOrder: Int = 0,
        isDefault: Bool = false,
        syncStatus: SyncStatus = .pending,
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.iconName = iconName
        self.colorHex = colorHex
        self.sortOrder = sortOrder
        self.isDefault = isDefault
        self.syncStatusRaw = syncStatus.rawValue
        self.updatedAt = SyncDate.truncated(updatedAt)
    }
}
