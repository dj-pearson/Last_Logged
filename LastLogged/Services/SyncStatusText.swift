import Foundation

extension SupabaseService {
    /// One line about the state of cloud backup.
    var statusText: String {
        if isSyncing { return String(localized: "sync.status.syncing") }
        if !isNetworkAvailable || lastFailure == .offline {
            return unsentCount == 0
                ? String(localized: "sync.status.offline")
                : String(localized: "sync.status.offlinePending \(unsentCount)")
        }
        if lastFailure != nil { return String(localized: "sync.status.failed") }
        // Not "waiting": these won't go by themselves. Settings offers Try Again and Discard.
        if refusedCount > 0 { return String(localized: "sync.status.refused \(refusedCount)") }
        if unsentCount > 0 { return String(localized: "sync.status.pending \(unsentCount)") }
        guard let date = lastSyncedAt else { return String(localized: "sync.status.never") }
        return String(localized: "sync.status.upToDate \(date.formatted(.relative(presentation: .named)))")
    }

    var statusIcon: String {
        if isSyncing { return "arrow.triangle.2.circlepath" }
        if !isNetworkAvailable || lastFailure == .offline { return "wifi.slash" }
        if lastFailure != nil { return "exclamationmark.icloud" }
        if refusedCount > 0 { return "xmark.icloud" }
        return unsentCount > 0 ? "icloud.and.arrow.up" : "checkmark.icloud"
    }
}
