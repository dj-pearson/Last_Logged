import Foundation

/// The decisions sync makes, kept free of SwiftData and networking so each one
/// can be tested on its own. The rules come from docs/platform-contract.md.
enum SyncPolicy {
    static let pullPageSize = 500
    static let pushBatchSize = 200
    /// Re-read this much before the cursor, because a row's `updated_at` is set
    /// when its transaction starts, not when it becomes visible.
    static let cursorOverlap: TimeInterval = 5 * 60

    /// The server forgets deletions after this long, so a phone that has been away
    /// longer can't learn about them from the cursor on.
    static let tombstoneLifetime: TimeInterval = 90 * 86_400

    static func needsFullResync(lastSyncedAt: Date?, now: Date) -> Bool {
        guard let lastSyncedAt else { return false }
        return now.timeIntervalSince(lastSyncedAt) >= tombstoneLifetime
    }

    /// Last edit wins. A local row survives a pull only when it has an edit the
    /// server hasn't seen and that edit is newer.
    static func keepsLocalRow(hasUnsentEdit: Bool, localEdit: Date, remoteEdit: Date) -> Bool {
        hasUnsentEdit && localEdit > remoteEdit
    }

    /// A row can be marked synced after a push only if it is still the version
    /// that was sent.
    static func isUnchanged(sentEdit: Date, currentEdit: Date) -> Bool {
        sentEdit == currentEdit
    }

    static func pullStart(cursor: Date?) -> PullPosition {
        guard let cursor else { return .beginning }
        return .since(cursor.addingTimeInterval(-cursorOverlap))
    }

    static func advancedCursor(_ current: Date?, seen: Date?) -> Date? {
        guard let seen else { return current }
        return max(current ?? seen, seen)
    }

    /// Clients store different fractions of a second.
    static func isSameMoment(_ a: Date?, _ b: Date?) -> Bool {
        switch (a, b) {
        case (nil, nil): return true
        case let (a?, b?): return abs(a.timeIntervalSince(b)) < 0.002
        default: return false
        }
    }

    static func validInterval(_ days: Int?) -> Int? {
        guard let days, days > 0 else { return nil }
        return min(days, 3650)
    }
}

/// Where the next page of a pull starts. Paging by the last row seen rather than
/// by offset means a row that changes mid-pull can't shift another one out of view.
enum PullPosition: Equatable, Sendable {
    case beginning
    case since(Date)
    case after(ServerTimestamp, id: UUID)

    /// The PostgREST filter for this position, as a (column, operator+value) pair
    /// or an `or` expression.
    var orFilter: String? {
        guard case .after(let stamp, let id) = self else { return nil }
        let time = "\"\(stamp.text)\""
        return "updated_at.gt.\(time),and(updated_at.eq.\(time),id.gt.\(id.uuidString.lowercased()))"
    }
}

// MARK: - Failures

/// Everything that can stop a sync, sorted by what the app should do about it.
enum SyncFailure: Error, Equatable, Sendable {
    /// No connection. Keep the changes and try again when it returns.
    case offline
    /// The server hiccuped or timed out. Worth retrying.
    case transient(String)
    /// The access token was refused.
    case unauthorized
    /// The server refused this particular row, and will refuse it again.
    case rowRejected(String)
    /// The request was refused for a reason retrying can't fix.
    case permanent(String)
    /// The account no longer exists: deleted here with the answer lost, or from
    /// another device. Its data is gone from the server too.
    case accountGone
    case cancelled

    /// What row level security says when an upsert hits a row of another account:
    /// the id is taken. Every row a sync writes carries the signed-in user's id, so
    /// for a sync table this is the only way to get it.
    static let ownedElsewhere = "42501"

    var isRetryable: Bool {
        if case .transient = self { return true }
        return false
    }

    static func from(urlError code: URLError.Code) -> SyncFailure {
        switch code {
        case .cancelled:
            return .cancelled
        case .notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .cannotConnectToHost,
             .dnsLookupFailed, .internationalRoamingOff, .callIsActive, .dataNotAllowed:
            return .offline
        default:
            return .transient("url_\(code.rawValue)")
        }
    }

    static func from(httpStatus status: Int) -> SyncFailure {
        switch status {
        case 401: return .unauthorized
        case 408, 425, 429, 500...599: return .transient("http_\(status)")
        default: return .permanent("http_\(status)")
        }
    }

    /// `code` is either a PostgREST code (PGRSTxxx) or a Postgres SQLSTATE.
    static func from(postgrestCode code: String?) -> SyncFailure {
        guard let code, !code.isEmpty else { return .permanent("unknown") }
        if ["PGRST301", "PGRST302", "PGRST303"].contains(code) { return .unauthorized }
        if ["PGRST000", "PGRST001", "PGRST002", "PGRST003"].contains(code) { return .transient(code) }
        if code.hasPrefix("PGRST") { return .permanent(code) }
        // 42501 is row level security or a missing grant. It never means the
        // session is over, so it must not sign anyone out.
        if code == ownedElsewhere || code == "P0001" { return .rowRejected(code) }
        switch code.prefix(2) {
        case "22", "23": return .rowRejected(code)
        case "08", "40", "53", "55", "57", "58", "XX": return .transient(code)
        default: return .permanent(code)
        }
    }
}

extension SyncFailure: LocalizedError {
    /// For logs. Screens describe these states in their own words.
    var errorDescription: String? {
        switch self {
        case .offline: "offline"
        case .unauthorized: "unauthorized"
        case .cancelled: "cancelled"
        case .transient(let code): "transient \(code)"
        case .rowRejected(let code): "row rejected \(code)"
        case .permanent(let code): "permanent \(code)"
        case .accountGone: "account gone"
        }
    }
}

struct RetryPolicy: Sendable {
    var maxAttempts = 3
    var baseDelay: TimeInterval = 1
    var sleep: @Sendable (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }

    func delay(afterAttempt attempt: Int) -> TimeInterval {
        baseDelay * pow(2, Double(attempt - 1))
    }

    func run<T: Sendable>(
        isolation: isolated (any Actor)? = #isolation,
        _ operation: () async throws -> T
    ) async throws -> T {
        var attempt = 1
        while true {
            do {
                return try await operation()
            } catch let failure as SyncFailure where failure.isRetryable && attempt < maxAttempts {
                try await sleep(delay(afterAttempt: attempt))
                attempt += 1
            }
        }
    }
}

// MARK: - Merging what two devices created on their own

/// Every install seeds the same default categories with its own ids. This works
/// out which copies to fold together once an account's rows have been pulled.
enum CategoryMerge {
    struct Candidate: Equatable, Sendable {
        let id: UUID
        let name: String
        let isDefault: Bool
        /// Known to exist in the account, as opposed to only on this device.
        let isRemote: Bool
    }

    /// Maps each redundant category to the one that replaces it.
    ///
    /// Every device has to reach the same answer without talking to the others,
    /// so among remote copies the lowest id wins.
    static func replacements(for categories: [Candidate]) -> [UUID: UUID] {
        var result: [UUID: UUID] = [:]
        let groups = Dictionary(grouping: categories) { key(for: $0.name) }
        for group in groups.values where group.count > 1 {
            let remote = group.filter(\.isRemote).sorted { $0.id.uuidString < $1.id.uuidString }
            guard let winner = remote.first(where: \.isDefault) ?? remote.first else { continue }
            for category in group where category.id != winner.id && category.isDefault {
                result[category.id] = winner.id
            }
        }
        return result
    }

    static func key(for name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}
