import Foundation

struct AuthUser: Equatable, Sendable {
    let id: UUID
    var email: String?
}

enum AuthEvent: Equatable, Sendable {
    /// What was stored on the device at launch, valid or not.
    case initial(AuthUser?)
    case signedIn(AuthUser)
    case refreshed(AuthUser)
    case signedOut
}

/// Whether someone is signed in. Changed only by `reduce`, so there is one place
/// that decides when a session counts as expired.
enum SessionState: Equatable, Sendable {
    /// Before the stored session has been read.
    case unknown
    /// Never signed in, or signed out on purpose. Nothing is wrong.
    case signedOut
    case signedIn(AuthUser)
    /// Was signed in and the server ended it. The local data is still theirs.
    case expired(AuthUser)

    var user: AuthUser? {
        if case .signedIn(let user) = self { return user }
        return nil
    }

    var isExpired: Bool {
        if case .expired = self { return true }
        return false
    }

    /// - Parameters:
    ///   - isRequested: the user pressed Sign Out or Delete Account.
    ///   - localOwner: the account the local data belongs to, if any. After a
    ///     relaunch it is the only evidence that a session used to exist.
    func reduce(_ event: AuthEvent, isRequested: Bool = false, localOwner: UUID? = nil) -> SessionState {
        switch event {
        case .initial(let user?), .signedIn(let user), .refreshed(let user):
            return .signedIn(user)
        case .initial(nil):
            guard let localOwner else { return .signedOut }
            return .expired(AuthUser(id: localOwner))
        case .signedOut:
            guard !isRequested else { return .signedOut }
            switch self {
            case .signedIn(let user), .expired(let user): return .expired(user)
            case .unknown, .signedOut: return .signedOut
            }
        }
    }
}
