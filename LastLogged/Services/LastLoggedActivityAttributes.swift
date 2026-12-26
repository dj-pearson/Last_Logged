import ActivityKit
import Foundation

/// Shared by the app, which starts and ends the Live Activity, and the widget
/// extension, which draws it.
struct LastLoggedActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// Drawn as a running clock by the system, so it never goes out of date.
        var loggedAt: Date
    }

    var trackerId: UUID
    /// Undoing this log takes the activity away.
    var logId: UUID
    var trackerName: String
    var iconName: String
}
