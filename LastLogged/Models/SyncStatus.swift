import Foundation

/// Stored as its raw value so `#Predicate` can filter on it.
enum SyncStatus: Int, Codable, Sendable {
    case synced = 0
    /// Has an edit the server hasn't accepted yet.
    case pending = 1
    /// The server refused this version of the row. Sending it again would fail
    /// the same way, so it waits for an edit or the next launch.
    case rejected = 2
}
