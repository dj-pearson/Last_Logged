import Foundation

/// The free plan, as agreed in docs/platform-contract.md.
enum FreeTierLimits {
    /// Archived trackers don't count.
    static let maxTrackers = 5
    /// Older entries are hidden, never deleted.
    static let maxHistoryPerItem = 10

    /// How many more active trackers fit, or nil for no limit. Never negative: after
    /// a downgrade someone can have more than the limit, and keeps them all.
    static func room(active: Int, isPremium: Bool) -> Int? {
        isPremium ? nil : max(0, maxTrackers - active)
    }

    static func allows(adding count: Int, active: Int, isPremium: Bool) -> Bool {
        guard let room = room(active: active, isPremium: isPremium) else { return true }
        return count <= room
    }
}

/// The free plan has no room. Nothing was written; the caller opens the paywall.
struct TrackerLimitReached: Error, Equatable {}
