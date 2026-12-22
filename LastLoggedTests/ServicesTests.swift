import SwiftData
import XCTest
@testable import LastLogged

@MainActor
final class FakeActivityHost: LiveActivityHost {
    var isAllowed = true
    private(set) var active: [RunningLiveActivity] = []
    private(set) var removals: [Date?] = []
    private(set) var staleAt: Date?

    func running() -> [RunningLiveActivity] { active }
    func start(_ attributes: LastLoggedActivityAttributes, loggedAt: Date, staleAt: Date) throws {
        active.append(RunningLiveActivity(id: UUID().uuidString, logId: attributes.logId, loggedAt: loggedAt))
        self.staleAt = staleAt
    }
    func end(id: String, removeAt: Date?) async {
        // The system takes a moment, and other work runs meanwhile.
        for _ in 0..<5 { await Task.yield() }
        active.removeAll { $0.id == id }
        removals.append(removeAt)
    }
}

@MainActor
final class ServicesTests: XCTestCase {
    // MARK: - Licenses

    /// The simulator can read the checkout the tests were built from.
    func testEveryPackageIsAcknowledged() throws {
        struct Resolved: Decodable {
            struct Pin: Decodable { let identity: String }
            let pins: [Pin]
        }
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let file = root.appending(
            path: "LastLogged.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
        )
        let packages = try JSONDecoder().decode(Resolved.self, from: Data(contentsOf: file)).pins.map(\.identity)
        let shown = Acknowledgement.load()
        XCTAssertEqual(Set(shown.map(\.package)), Set(packages))
        XCTAssertTrue(shown.allSatisfy { $0.text.contains("Copyright") && $0.text.count > 900 })
    }

    // MARK: - Live Activity

    func testOneActivityAtATimeForFiveMinutes() async throws {
        let host = FakeActivityHost()
        var now = Date(timeIntervalSince1970: 1_000_000)
        let manager = LiveActivityManager(host: host, now: { now }, sleep: { _ in try await Task.sleep(for: .seconds(60)) })
        let item = TrackerItem(name: "Oil Change", categoryId: UUID())
        let first = CompletionLog(trackerItemId: item.id), second = CompletionLog(trackerItemId: item.id)

        await manager.show(tracker: item, log: first)
        await manager.show(tracker: item, log: second)
        XCTAssertEqual(host.active.map(\.logId), [second.id])
        XCTAssertEqual(host.staleAt, now.addingTimeInterval(300))

        // Undoing the earlier log doesn't concern the one on screen.
        await manager.logWasUndone(first.id)
        XCTAssertEqual(host.active.count, 1)
        now += 299
        await manager.endExpired()
        XCTAssertEqual(host.active.count, 1)
        now += 1
        await manager.endExpired()
        XCTAssertTrue(host.active.isEmpty)

        await manager.show(tracker: item, log: first)
        await manager.logWasUndone(first.id)
        XCTAssertTrue(host.active.isEmpty)

        // Leaving the app hands iOS the time to take it down.
        await manager.show(tracker: item, log: first)
        await manager.appIsAboutToSuspend()
        XCTAssertEqual(host.removals.last ?? nil, now.addingTimeInterval(300))

        host.isAllowed = false
        await manager.show(tracker: item, log: first)
        XCTAssertTrue(host.active.isEmpty)
        await manager.endAll()
    }

    func testTwoQuickLogsShowOnlyTheSecond() async throws {
        let host = FakeActivityHost()
        let manager = LiveActivityManager(host: host, sleep: { _ in try await Task.sleep(for: .seconds(60)) })
        let item = TrackerItem(name: "Oil Change", categoryId: UUID())
        let logs = (0..<4).map { _ in CompletionLog(trackerItemId: item.id) }
        await manager.show(tracker: item, log: logs[0])

        let first = Task { await manager.show(tracker: item, log: logs[1]) }
        let second = Task { await manager.show(tracker: item, log: logs[2]) }
        await first.value
        await second.value
        XCTAssertEqual(host.active.map(\.logId), [logs[2].id])

        // Undone while the one before it is still being taken down.
        let third = Task { await manager.show(tracker: item, log: logs[3]) }
        await Task.yield()
        await manager.logWasUndone(logs[3].id)
        await third.value
        XCTAssertTrue(host.active.isEmpty)
        await manager.endAll()
    }

    func testTheTimerEndsIt() async throws {
        let host = FakeActivityHost()
        var now = Date()
        let manager = LiveActivityManager(host: host, now: { now }, sleep: { _ in })
        let item = TrackerItem(name: "Oil Change", categoryId: UUID())
        await manager.show(tracker: item, log: CompletionLog(trackerItemId: item.id))
        now += 400
        for _ in 0..<50 where !host.active.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(host.active.isEmpty)
    }

    // MARK: - Toasts

    func testToastsLeaveUnlessSomeoneNeedsMoreTime() async throws {
        let quick = ToastCenter(staysUntilDismissed: { false }, sleep: { _ in })
        quick.show("Logged")
        for _ in 0..<50 where quick.current != nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertNil(quick.current)
        quick.show("Not saved", kind: .failure)
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(quick.current?.message, "Not saved")

        let voiceOver = ToastCenter(staysUntilDismissed: { true }, sleep: { _ in })
        var undone = 0
        voiceOver.show("Logged") { undone += 1 }
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertNotNil(voiceOver.current)
        voiceOver.undo()
        voiceOver.undo()
        XCTAssertEqual(undone, 1)
    }

    // MARK: - A database that won't open

    func testRecoveringFromADatabaseThatWontOpen() throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "Last Logged.sqlite")
        try Data("this is not a database".utf8).write(to: url)

        var starts = 0
        let store = AppStore(url: url, open: { try LocalStore.makeContainer(url: url) }, onOpen: { _ in starts += 1 })
        guard case .failed = store.state else { return XCTFail("a broken file opened") }
        XCTAssertEqual(starts, 0)
        XCTAssertTrue(store.files.contains { $0.lastPathComponent == "Last Logged.sqlite" })
        store.retry()
        guard case .failed = store.state else { return XCTFail("a broken file opened") }

        store.reset()
        guard case .ready(let container) = store.state else { return XCTFail("still broken after a reset") }
        XCTAssertEqual(starts, 1)
        XCTAssertFalse(store.resetFailed)
        try DataSeeder.seedDefaultCategoriesIfNeeded(modelContext: container.mainContext)
        XCTAssertEqual(try container.mainContext.fetchCount(TrackerStore.liveCategories()), 6)
        store.retry()
        XCTAssertEqual(starts, 1)
    }

    // MARK: - Saving

    func testAFailedWriteLeavesNothingBehind() throws {
        let phone = try Phone(FakeDatabase())
        struct Refused: Error {}
        let writer = LocalWriter(context: phone.context) { XCTFail("announced a change that didn't happen") }
        XCTAssertThrowsError(try writer.write("test") { context in
            context.insert(TrackerItem(name: "Half done", categoryId: UUID()))
            throw Refused()
        }) { XCTAssertEqual(LocalWriter.message(for: $0), String(localized: "error.saveFailed")) }
        XCTAssertTrue(try phone.trackers().isEmpty)
    }

    func testWidgetLinks() {
        let id = UUID()
        XCTAssertEqual(DeepLinkRouter.parse(DeepLinkRouter.trackerURL(id)), .trackerDetail(id))
        XCTAssertEqual(DeepLinkRouter.parse(DeepLinkRouter.premiumURL), .premium)
        XCTAssertNil(DeepLinkRouter.parse(URL(string: "https://lastlogged.com/premium")!))
    }
}
