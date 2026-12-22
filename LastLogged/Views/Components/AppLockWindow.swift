import SwiftUI
import UIKit

/// Draws the lock in its own window, one per scene, above every sheet and alert. An
/// overlay inside the app's views leaves whatever is presented on top of them
/// readable.
@MainActor
final class AppLockWindows: NSObject {
    private let lock: BiometricService
    private var windows: [String: UIWindow] = [:]
    private var inactiveScenes: Set<String> = []

    init(lock: BiometricService) {
        self.lock = lock
        super.init()
    }

    /// Call before the first scene connects, or a locked app shows its content for a
    /// moment at launch.
    func start() {
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(willConnect), name: UIScene.willConnectNotification, object: nil)
        center.addObserver(self, selector: #selector(didDisconnect), name: UIScene.didDisconnectNotification, object: nil)
        center.addObserver(self, selector: #selector(didActivate), name: UIScene.didActivateNotification, object: nil)
        center.addObserver(
            self, selector: #selector(willDeactivate), name: UIScene.willDeactivateNotification, object: nil
        )
        // The app, not a scene: on iPad one window can close while another is in use.
        center.addObserver(
            self, selector: #selector(didEnterBackground), name: UIApplication.didEnterBackgroundNotification, object: nil
        )
        lock.onChange = { [weak self] in self?.updateAll() }
    }

    @objc private func willConnect(_ notification: Notification) {
        guard let scene = notification.object as? UIWindowScene else { return }
        inactiveScenes.insert(scene.session.persistentIdentifier)
        update(scene)
    }

    @objc private func didDisconnect(_ notification: Notification) {
        guard let scene = notification.object as? UIWindowScene else { return }
        windows[scene.session.persistentIdentifier] = nil
        inactiveScenes.remove(scene.session.persistentIdentifier)
    }

    @objc private func didActivate(_ notification: Notification) {
        guard let scene = notification.object as? UIWindowScene else { return }
        inactiveScenes.remove(scene.session.persistentIdentifier)
        update(scene)
        Task { await lock.didBecomeActive() }
    }

    @objc private func willDeactivate(_ notification: Notification) {
        guard let scene = notification.object as? UIWindowScene else { return }
        inactiveScenes.insert(scene.session.persistentIdentifier)
        update(scene)
    }

    @objc private func didEnterBackground() {
        lock.didEnterBackground()
    }

    private func updateAll() {
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes { update(scene) }
    }

    private func update(_ scene: UIWindowScene) {
        let id = scene.session.persistentIdentifier
        let cover = lock.state.cover(isActive: !inactiveScenes.contains(id))
        guard cover != .none else {
            windows[id]?.isHidden = true
            windows[id] = nil
            return
        }
        if cover == .locked {
            // The keyboard has a window of its own, above this one.
            scene.windows.forEach { $0.endEditing(true) }
        }
        let window = windows[id] ?? {
            let window = UIWindow(windowScene: scene)
            window.windowLevel = .alert + 1
            window.accessibilityViewIsModal = true
            windows[id] = window
            return window
        }()
        window.rootViewController = UIHostingController(rootView: AppLockView(cover: cover, lock: lock))
        window.isHidden = false
    }
}

private struct AppLockView: View {
    let cover: AppCover
    let lock: BiometricService

    var body: some View {
        ZStack {
            Color(.systemBackground).ignoresSafeArea()
            if cover == .locked {
                VStack(spacing: 24) {
                    Image(systemName: lock.method.icon)
                        .font(.system(size: 56))
                        .foregroundStyle(Color.accentColor)
                        .accessibilityHidden(true)
                    Text("Last Logged is locked")
                        .font(.title2.bold())
                        .multilineTextAlignment(.center)
                    Button("Unlock") { Task { await lock.unlock() } }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                }
                .padding(24)
            }
        }
    }
}
