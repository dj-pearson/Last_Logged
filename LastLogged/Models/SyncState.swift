import Foundation
import SwiftData

/// Who the local data belongs to and how far it has been synced.
///
/// This lives in the same database as the rows it describes. It used to be in the
/// Keychain, which outlives an uninstall: a reinstalled app then believed it was
/// up to date and never asked for the user's older trackers.
@Model
final class SyncState {
    var ownerAuthId: UUID?
    var categoryCursor: Date?
    var trackerCursor: Date?
    var logCursor: Date?
    var lastSyncedAt: Date?

    init(ownerAuthId: UUID? = nil) {
        self.ownerAuthId = ownerAuthId
    }

    /// True until one whole pass has succeeded for this owner.
    var needsFullPull: Bool {
        categoryCursor == nil && trackerCursor == nil && logCursor == nil && lastSyncedAt == nil
    }

    static func existing(in context: ModelContext) throws -> SyncState? {
        try context.fetch(FetchDescriptor<SyncState>()).first
    }

    static func current(in context: ModelContext) throws -> SyncState {
        if let state = try existing(in: context) { return state }
        let state = SyncState()
        context.insert(state)
        return state
    }
}
