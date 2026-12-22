import Foundation

/// The server side of a sync pass. Implementations throw `SyncFailure`.
protocol SyncBackend: Sendable {
    /// Rows at `position` or later, tombstones included, ordered by
    /// `updated_at, id`.
    func pull<Row: SyncRow>(
        _ type: Row.Type, userId: UUID, from position: PullPosition, limit: Int
    ) async throws -> [Row]

    /// Inserts or updates by id in one request. The server ignores a row whose
    /// `client_updated_at` is older than what it holds.
    func push<Row: SyncRow>(_ rows: [Row]) async throws
}
