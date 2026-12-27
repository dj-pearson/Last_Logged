import Foundation
import Observation
import UIKit

/// The one message at the bottom of the screen. A new one replaces the last.
@MainActor
@Observable
final class ToastCenter {
    enum Kind: Equatable {
        case done, milestone, failure
    }

    struct Toast: Identifiable {
        let id = UUID()
        let message: String
        let kind: Kind
        let undo: (() -> Void)?
    }

    static let duration: TimeInterval = 5

    private(set) var current: Toast?

    @ObservationIgnored private let staysUntilDismissed: () -> Bool
    @ObservationIgnored private let sleep: @Sendable (TimeInterval) async throws -> Void
    @ObservationIgnored private var timer: Task<Void, Never>?

    /// - Parameter staysUntilDismissed: true for someone who can't be expected to reach
    ///   Undo in five seconds.
    init(
        staysUntilDismissed: @escaping () -> Bool = {
            #if DEBUG
            if DemoMode.current?.toastsStay == true { return true }
            #endif
            return UIAccessibility.isVoiceOverRunning || UIAccessibility.isSwitchControlRunning
        },
        sleep: @escaping @Sendable (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }
    ) {
        self.staysUntilDismissed = staysUntilDismissed
        self.sleep = sleep
    }

    /// Whether the message on screen will go by itself.
    var leavesByItself: Bool { timer != nil }

    func show(_ message: String, kind: Kind = .done, undo: (() -> Void)? = nil) {
        timer?.cancel()
        timer = nil
        let toast = Toast(message: message, kind: kind, undo: undo)
        current = toast
        AccessibilityNotification.Announcement(message).post()
        // An error stays until it was read.
        guard kind != .failure, !staysUntilDismissed() else { return }
        timer = Task { [weak self, sleep] in
            try? await sleep(Self.duration)
            guard !Task.isCancelled, self?.current?.id == toast.id else { return }
            self?.dismiss()
        }
    }

    func dismiss() {
        timer?.cancel()
        timer = nil
        current = nil
    }

    func undo() {
        let action = current?.undo
        dismiss()
        action?()
    }
}
