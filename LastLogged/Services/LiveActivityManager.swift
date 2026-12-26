import ActivityKit
import Foundation
import UIKit

/// The part of ActivityKit the app uses, so the rules below can be tested.
@MainActor
protocol LiveActivityHost {
    var isAllowed: Bool { get }
    func running() -> [RunningLiveActivity]
    func start(_ attributes: LastLoggedActivityAttributes, loggedAt: Date, staleAt: Date) throws
    /// Leaves the lock screen at `removeAt`, or at once.
    func end(id: String, removeAt: Date?) async
}

struct RunningLiveActivity: Equatable, Sendable {
    let id: String
    let logId: UUID
    let loggedAt: Date
}

/// Shows the last log on the lock screen and in the Dynamic Island for five minutes.
/// Never more than one: a second log replaces the first.
@MainActor
final class LiveActivityManager {
    static let shared = LiveActivityManager(host: SystemLiveActivityHost())

    static let lifetime: TimeInterval = 5 * 60

    private let host: any LiveActivityHost
    private let now: () -> Date
    private let sleep: @Sendable (TimeInterval) async throws -> Void
    private var timer: Task<Void, Never>?
    /// The log about to be shown. Ending the previous activity takes a moment, and
    /// another log, an undo or a sign-out may come in between.
    private var upNext: UUID?

    init(
        host: any LiveActivityHost,
        now: @escaping () -> Date = { Date() },
        sleep: @escaping @Sendable (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }
    ) {
        self.host = host
        self.now = now
        self.sleep = sleep
    }

    /// Does nothing when the user has Live Activities turned off.
    func show(tracker: TrackerItem, log: CompletionLog) async {
        guard host.isAllowed else { return }
        let attributes = LastLoggedActivityAttributes(
            trackerId: tracker.id, logId: log.id, trackerName: tracker.name, iconName: tracker.iconName
        )
        timer?.cancel()
        upNext = attributes.logId
        await endRunning()
        guard upNext == attributes.logId else { return }
        upNext = nil
        let started = now()
        do {
            try host.start(attributes, loggedAt: started, staleAt: started.addingTimeInterval(Self.lifetime))
        } catch {
            // The log itself is saved. The system refuses activities for reasons of its
            // own, such as too many of them, and there is nothing to tell the user.
            AnalyticsService.shared.trackError("live_activity", error: error)
            return
        }
        timer = Task { [weak self, sleep] in
            try? await sleep(Self.lifetime)
            guard !Task.isCancelled else { return }
            await self?.endExpired()
        }
    }

    func logWasUndone(_ logId: UUID) async {
        if upNext == logId { upNext = nil }
        for activity in host.running() where activity.logId == logId {
            await host.end(id: activity.id, removeAt: nil)
        }
    }

    /// After five minutes without the app running, nobody is there to end the activity.
    /// Hand iOS the time while we still can.
    func appIsAboutToSuspend() async {
        for activity in host.running() {
            await host.end(id: activity.id, removeAt: activity.loggedAt.addingTimeInterval(Self.lifetime))
        }
    }

    /// Also run at launch, for one left by an app that was killed.
    func endExpired() async {
        for activity in host.running() where now().timeIntervalSince(activity.loggedAt) >= Self.lifetime {
            await host.end(id: activity.id, removeAt: nil)
        }
    }

    func endAll() async {
        timer?.cancel()
        timer = nil
        upNext = nil
        await endRunning()
    }

    private func endRunning() async {
        for activity in host.running() { await host.end(id: activity.id, removeAt: nil) }
    }

    // MARK: - Leaving the app

    private var leaving: Task<Void, Never>?

    /// Ending an activity takes it out of the Dynamic Island at once, so keep it going
    /// for most of the time iOS grants an app that was just left.
    func appDidEnterBackground() {
        guard !host.running().isEmpty else { return }
        let task = UIApplication.shared.beginBackgroundTask()
        leaving = Task { [sleep] in
            try? await sleep(20)
            if !Task.isCancelled { await appIsAboutToSuspend() }
            UIApplication.shared.endBackgroundTask(task)
        }
    }

    func appDidBecomeActive() {
        leaving?.cancel()
        leaving = nil
        Task { await endExpired() }
    }
}

struct SystemLiveActivityHost: LiveActivityHost {
    var isAllowed: Bool { ActivityAuthorizationInfo().areActivitiesEnabled }

    func running() -> [RunningLiveActivity] {
        Activity<LastLoggedActivityAttributes>.activities
            .filter { $0.activityState == .active || $0.activityState == .stale }
            .map { RunningLiveActivity(id: $0.id, logId: $0.attributes.logId, loggedAt: $0.content.state.loggedAt) }
    }

    func start(_ attributes: LastLoggedActivityAttributes, loggedAt: Date, staleAt: Date) throws {
        _ = try Activity.request(
            attributes: attributes,
            content: ActivityContent(state: .init(loggedAt: loggedAt), staleDate: staleAt),
            pushType: nil
        )
    }

    func end(id: String, removeAt: Date?) async {
        for activity in Activity<LastLoggedActivityAttributes>.activities where activity.id == id {
            await activity.end(nil, dismissalPolicy: removeAt.map { .after($0) } ?? .immediate)
        }
    }
}
