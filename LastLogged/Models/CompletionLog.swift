import Foundation
import SwiftData

@Model
final class CompletionLog {
    @Attribute(.unique) var id: UUID
    var trackerItemId: UUID
    var completedAt: Date
    var notes: String?
    var syncStatusRaw: Int = 1
    /// When the user last edited this row. Rows from before sync tracked edits
    /// start at 1970, so the server's copy wins if there is one.
    var updatedAt: Date = Date(timeIntervalSince1970: 0)
    var deletedAt: Date?

    init(
        id: UUID = UUID(),
        trackerItemId: UUID,
        completedAt: Date = Date(),
        notes: String? = nil,
        syncStatus: SyncStatus = .pending,
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.trackerItemId = trackerItemId
        self.completedAt = SyncDate.truncated(completedAt)
        self.notes = notes
        self.syncStatusRaw = syncStatus.rawValue
        self.updatedAt = SyncDate.truncated(updatedAt)
    }
}
