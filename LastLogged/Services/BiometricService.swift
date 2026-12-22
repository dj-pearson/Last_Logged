import Foundation
import LocalAuthentication

/// How this device checks who is holding it.
enum UnlockMethod: Equatable, Sendable {
    case faceID, touchID, opticID
    case passcode
    /// No passcode is set, so there is nothing to check against.
    case none

    var name: String {
        switch self {
        case .faceID: return String(localized: "Face ID")
        case .touchID: return String(localized: "Touch ID")
        case .opticID: return String(localized: "Optic ID")
        case .passcode, .none: return String(localized: "Passcode")
        }
    }

    var icon: String {
        switch self {
        case .faceID: return "faceid"
        case .touchID: return "touchid"
        case .opticID: return "opticid"
        case .passcode, .none: return "lock.fill"
        }
    }
}

@MainActor
protocol DeviceAuthenticator {
    var method: UnlockMethod { get }
    func authenticate(reason: String) async -> Bool
}

struct SystemAuthenticator: DeviceAuthenticator {
    var method: UnlockMethod {
        let context = LAContext()
        // Biometrics or the passcode. A phone without Face ID can still be locked.
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else { return .none }
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) else {
            return .passcode
        }
        switch context.biometryType {
        case .faceID: return .faceID
        case .touchID: return .touchID
        case .opticID: return .opticID
        case .none: return .passcode
        @unknown default: return .passcode
        }
    }

    func authenticate(reason: String) async -> Bool {
        // Offers the passcode by itself when biometrics fail.
        (try? await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) ?? false
    }
}

/// The app lock. `AppLockWindow` draws it.
@MainActor
@Observable
final class BiometricService {
    static let shared = BiometricService(authenticator: SystemAuthenticator(), defaults: .standard)

    private static let key = "biometricLockEnabled"

    private(set) var state: AppLockState {
        didSet { onChange() }
    }

    var isEnabled: Bool { state.isEnabled }
    /// Looked up each time: people change this in the Settings app.
    var method: UnlockMethod { authenticator.method }

    @ObservationIgnored var onChange: () -> Void = {}
    @ObservationIgnored private let authenticator: any DeviceAuthenticator
    @ObservationIgnored private let defaults: UserDefaults

    init(authenticator: any DeviceAuthenticator, defaults: UserDefaults) {
        self.authenticator = authenticator
        self.defaults = defaults
        state = AppLockState(isEnabled: defaults.bool(forKey: Self.key))
    }

    func didEnterBackground() {
        state.didEnterBackground()
    }

    func didBecomeActive() async {
        guard state.shouldAskOnActivation() else { return }
        await unlock()
    }

    func unlock() async {
        // If the passcode has since been removed, the phone itself is open to anyone,
        // and staying locked would only shut the owner out of their data for good.
        if authenticator.method == .none {
            state.unlock()
        } else if await authenticator.authenticate(reason: String(localized: "Unlock Last Logged")) {
            state.unlock()
        }
    }

    /// Asks both ways: turning the lock off is exactly what someone holding another
    /// person's unlocked phone would do.
    func setEnabled(_ isEnabled: Bool) async {
        guard isEnabled != state.isEnabled else { return }
        guard authenticator.method != .none || !isEnabled else { return }
        let reason = isEnabled
            ? String(localized: "Turn on the app lock")
            : String(localized: "Turn off the app lock")
        if authenticator.method != .none {
            guard await authenticator.authenticate(reason: reason) else { return }
        }
        defaults.set(isEnabled, forKey: Self.key)
        state.isEnabled = isEnabled
        state.unlock()
    }
}
