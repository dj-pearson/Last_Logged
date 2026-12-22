/// What covers the app right now.
enum AppCover: Equatable {
    case none
    /// Hides the content while the app is in the switcher or behind a system panel.
    case shield
    case locked
}

struct AppLockState: Equatable {
    var isEnabled: Bool
    private(set) var isLocked: Bool
    /// iOS makes the app inactive while it asks for Face ID, so becoming active again
    /// can't by itself mean "ask": cancelling would bring the question straight back.
    private var hasAsked = false

    init(isEnabled: Bool) {
        self.isEnabled = isEnabled
        isLocked = isEnabled
    }

    func cover(isActive: Bool) -> AppCover {
        guard isEnabled else { return .none }
        if isLocked { return .locked }
        return isActive ? .none : .shield
    }

    mutating func didEnterBackground() {
        guard isEnabled else { return }
        isLocked = true
        hasAsked = false
    }

    /// Returns true once per lock. After that the user taps Unlock.
    mutating func shouldAskOnActivation() -> Bool {
        guard isEnabled, isLocked, !hasAsked else { return false }
        hasAsked = true
        return true
    }

    mutating func unlock() {
        isLocked = false
    }
}
