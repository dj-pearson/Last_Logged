import Foundation
import SwiftData

// The model classes in the other files of this folder are always the newest
// version. When one of them changes shape:
//   1. Copy the current classes into a frozen enum here, as SchemaV1 does.
//   2. Point a new SchemaVn at the live classes.
//   3. Add a stage to LastLoggedMigrationPlan, and a case to SchemaMigrationTests.

enum SchemaV2: VersionedSchema {
    static let versionIdentifier = Schema.Version(2, 0, 0)

    static var models: [any PersistentModel.Type] {
        [TrackerItem.self, CompletionLog.self, TrackerCategory.self, SyncState.self]
    }
}

/// The first schema, frozen. Only trackers knew whether they had been synced.
enum SchemaV1: VersionedSchema {
    static let versionIdentifier = Schema.Version(1, 0, 0)

    static var models: [any PersistentModel.Type] {
        [TrackerItem.self, CompletionLog.self, TrackerCategory.self]
    }

    enum SyncStatus: Int, Codable {
        case synced
        case pending
        case conflict
    }

    @Model
    final class TrackerItem {
        @Attribute(.unique) var id: UUID
        var name: String
        var categoryId: UUID
        var reminderIntervalDays: Int?
        var lastCompletedAt: Date?
        var createdAt: Date
        var sortOrder: Int
        var iconName: String
        var isArchived: Bool
        var syncStatus: SyncStatus
        var updatedAt: Date

        init(id: UUID, name: String, categoryId: UUID, lastCompletedAt: Date?, updatedAt: Date) {
            self.id = id
            self.name = name
            self.categoryId = categoryId
            self.lastCompletedAt = lastCompletedAt
            createdAt = updatedAt
            sortOrder = 0
            iconName = "checkmark.circle"
            isArchived = false
            syncStatus = .synced
            self.updatedAt = updatedAt
        }
    }

    @Model
    final class CompletionLog {
        @Attribute(.unique) var id: UUID
        var trackerItemId: UUID
        var completedAt: Date
        var notes: String?

        init(id: UUID, trackerItemId: UUID, completedAt: Date, notes: String?) {
            self.id = id
            self.trackerItemId = trackerItemId
            self.completedAt = completedAt
            self.notes = notes
        }
    }

    @Model
    final class TrackerCategory {
        @Attribute(.unique) var id: UUID
        var name: String
        var iconName: String
        var colorHex: String
        var sortOrder: Int
        var isDefault: Bool

        init(id: UUID, name: String) {
            self.id = id
            self.name = name
            iconName = "house.fill"
            colorHex = "#4A90D9"
            sortOrder = 0
            isDefault = true
        }
    }
}

enum LastLoggedMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] {
        [SchemaV1.self, SchemaV2.self]
    }

    /// Every migrated row starts out pending. With no cursor the first pass pulls
    /// the whole account, and the edit times decide what is actually sent.
    static var stages: [MigrationStage] {
        [.lightweight(fromVersion: SchemaV1.self, toVersion: SchemaV2.self)]
    }
}
