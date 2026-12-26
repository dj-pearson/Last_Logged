import SwiftData
import XCTest
@testable import LastLogged

/// iOS's notification center, in memory.
final class FakeReminderCenter: ReminderCenter, @unchecked Sendable {
    private let lock = NSLock()
    private var _access = ReminderAccess.allowed
    private var _pending: [String: PlannedReminder] = [:]
    private var _delivered: [(id: String, trackerId: UUID)] = []
    private var running = 0
    private var _overlapped = false

    var status: ReminderAccess {
        get { lock.withLock { _access } }
        set { lock.withLock { _access = newValue } }
    }
    var pending: [PlannedReminder] { lock.withLock { _pending.values.sorted { $0.fireAt < $1.fireAt } } }
    var onScreen: [(id: String, trackerId: UUID)] {
        get { lock.withLock { _delivered } }
        set { lock.withLock { _delivered = newValue } }
    }
    /// Drop the last to fire past this many, as iOS does.
    var limit = Int.max
    /// Two runs were adding and removing at the same time.
    var overlapped: Bool { lock.withLock { _overlapped } }

    func access() async -> ReminderAccess { status }

    func requestAccess() async -> ReminderAccess {
        lock.withLock { _access = .allowed }
        return .allowed
    }

    func add(_ reminder: PlannedReminder) async {
        lock.withLock {
            running += 1
            if running > 1 { _overlapped = true }
        }
        await Task.yield()
        lock.withLock {
            running -= 1
            _pending[reminder.id] = reminder
            if _pending.count > limit, let last = _pending.values.max(by: { $0.fireAt < $1.fireAt }) {
                _pending[last.id] = nil
            }
        }
    }

    func pendingIds() async -> [String] { lock.withLock { Array(_pending.keys) } }
    func removePending(_ ids: [String]) { lock.withLock { ids.forEach { _pending[$0] = nil } } }
    func delivered() async -> [(id: String, trackerId: UUID)] { onScreen }
    func removeDelivered(_ ids: [String]) { lock.withLock { _delivered.removeAll { ids.contains($0.id) } } }
}

@MainActor
final class NotificationServiceTests: XCTestCase {
    private var phone: Phone!
    private var center: FakeReminderCenter!
    private var preferences: ReminderPreferences!
    private var service: NotificationService!

    override func setUp() async throws {
        phone = try Phone(FakeDatabase())
        center = FakeReminderCenter()
        preferences = .scratch()
        service = NotificationService(center: center, preferences: preferences)
        service.start(container: phone.container)
    }

    override func tearDown() async throws {
        await service.refreshAndWait()
        service = nil
        phone = nil
    }

    // MARK: - Settings

    func testTurningRemindersOffRemovesThemAndKeepsNewOnesOut() async throws {
        _ = try phone.addTracker("Oil Change", interval: 30)
        await service.refreshAndWait()
        XCTAssertFalse(center.pending.isEmpty)

        service.isEnabled = false
        await service.refreshAndWait()
        XCTAssertTrue(center.pending.isEmpty)

        _ = try phone.addTracker("Haircut", interval: 7)
        await service.refreshAndWait()
        XCTAssertTrue(center.pending.isEmpty)

        service.isEnabled = true
        await service.refreshAndWait()
        XCTAssertEqual(Set(center.pending.map(\.name)), ["Oil Change", "Haircut"])
    }

    func testChangingTheTimeMovesEveryReminderAndMidnightSticks() async throws {
        _ = try phone.addTracker("Oil Change", interval: 30)
        await service.refreshAndWait()
        let count = center.pending.count

        service.time = ReminderTime(hour: 0, minute: 0)
        await service.refreshAndWait()
        XCTAssertEqual(center.pending.count, count, "moved, not added")
        for reminder in center.pending {
            XCTAssertEqual(Calendar.current.component(.hour, from: reminder.fireAt), 0)
        }
        XCTAssertEqual(NotificationService(center: center, preferences: preferences).time, ReminderTime(hour: 0))
    }

    func testSettingsFromEarlierVersionsAreKept() {
        let old = UserDefaults(suiteName: "old-\(UUID().uuidString)")!
        XCTAssertTrue(preferences.isEnabled)
        XCTAssertEqual(preferences.time, ReminderTime(hour: 9, minute: 0))
        old.set(false, forKey: "remindersEnabled")
        old.set(20, forKey: "defaultReminderHour")
        old.set(15, forKey: "defaultReminderMinute")
        preferences.importSettings(from: old)
        XCTAssertFalse(preferences.isEnabled)
        XCTAssertEqual(preferences.time, ReminderTime(hour: 20, minute: 15))
        XCTAssertNil(old.object(forKey: "defaultReminderHour"))
    }

    // MARK: - Following the data

    func testLoggingAnywhereMovesTheNextReminder() async throws {
        let past = Date().addingTimeInterval(-40 * 86_400)
        let item = try phone.addTracker("Oil Change", interval: 30)
        TrackerStore.logCompletion(for: item, at: past, in: phone.context)
        try phone.context.save()
        await service.refreshAndWait()
        let before = try XCTUnwrap(center.pending.first?.fireAt)
        center.onScreen = [(id: "shown", trackerId: item.id)]

        // What a sync or the widget leaves behind: a newer log, and the signal.
        TrackerStore.logCompletion(for: item, in: phone.context)
        try phone.context.save()
        NotificationCenter.default.post(name: .localDataDidChange, object: nil)
        await service.refreshAndWait()

        let after = try XCTUnwrap(center.pending.first)
        XCTAssertGreaterThan(after.fireAt.timeIntervalSince(before), 25 * 86_400)
        XCTAssertEqual(after.daysSinceLast, 30)
        XCTAssertTrue(center.onScreen.isEmpty, "the reminder on screen has been answered")
    }

    func testBurstsOfChangesDoNotOverlap() async throws {
        for day in 1...20 { _ = try phone.addTracker("Tracker \(day)", interval: day) }
        for _ in 0..<10 { service.refresh() }
        async let one: Void = service.refreshAndWait()
        async let two: Void = service.refreshAndWait()
        _ = await (one, two)
        XCTAssertFalse(center.overlapped)
        XCTAssertEqual(center.pending.count, 64)
        XCTAssertEqual(Set(center.pending.map(\.trackerId)).count, 20)
    }

    // MARK: - One tracker

    func testAMutedTrackerStaysQuiet() async throws {
        let quiet = try phone.addTracker("Oil Change", interval: 30)
        _ = try phone.addTracker("Haircut", interval: 30)
        service.setMuted(true, trackerId: quiet.id)
        await service.refreshAndWait()
        XCTAssertEqual(Set(center.pending.map(\.name)), ["Haircut"])

        service.setMuted(false, trackerId: quiet.id)
        await service.refreshAndWait()
        XCTAssertEqual(Set(center.pending.map(\.name)), ["Haircut", "Oil Change"])
    }

    func testSnoozeComesBackTomorrow() async throws {
        let item = try phone.addTracker("Oil Change", interval: 1)
        TrackerStore.logCompletion(for: item, at: Date().addingTimeInterval(-3 * 86_400), in: phone.context)
        try phone.context.save()
        center.onScreen = [(id: "shown", trackerId: item.id)]
        await service.snoozeUntilTomorrow(trackerId: item.id)
        let first = try XCTUnwrap(center.pending.first)
        XCTAssertTrue(Calendar.current.isDateInTomorrow(first.fireAt))
        XCTAssertTrue(center.onScreen.isEmpty)
    }

    // MARK: - Permission

    func testPermissionIsOfferedOnceAndOnlyWhenThereIsSomethingToRemindAbout() async throws {
        center.status = .notAsked
        await service.refreshAndWait()
        XCTAssertFalse(service.shouldOffer)

        _ = try phone.addTracker("Oil Change", interval: 30)
        await service.refreshAndWait()
        XCTAssertTrue(service.shouldOffer)
        XCTAssertTrue(center.pending.isEmpty)

        await service.requestAccess()
        XCTAssertFalse(service.shouldOffer)
        XCTAssertFalse(center.pending.isEmpty)
        XCTAssertTrue(preferences.wasOffered)
    }

    func testDeniedPermissionSchedulesNothing() async throws {
        center.status = .denied
        _ = try phone.addTracker("Oil Change", interval: 30)
        await service.refreshAndWait()
        XCTAssertEqual(service.access, .denied)
        XCTAssertTrue(center.pending.isEmpty)
    }

    func testAFullListDoesNotPushOutTheReminderJustMoved() async throws {
        center.limit = ReminderPlan.systemLimit
        let past = Date().addingTimeInterval(-9 * 86_400)
        // As many trackers as iOS has places, so there is no spare one for the new date.
        let items = try (0..<ReminderPlan.systemLimit).map { try phone.addTracker("Tracker \($0)", interval: 10) }
        for item in items { TrackerStore.logCompletion(for: item, at: past, in: phone.context) }
        try phone.context.save()
        await service.refreshAndWait()
        XCTAssertEqual(Set(center.pending.map(\.trackerId)), Set(items.map(\.id)))

        TrackerStore.logCompletion(for: items[0], in: phone.context)
        try phone.context.save()
        await service.refreshAndWait()
        XCTAssertEqual(center.pending.count, ReminderPlan.systemLimit)
        XCTAssertTrue(center.pending.contains { $0.trackerId == items[0].id }, "logged last, so due last")
    }

    // MARK: - Words

    func testTheTextCountsDays() {
        XCTAssertEqual(ReminderText.body(daysSinceLast: 1), "Last logged 1 day ago.")
        XCTAssertEqual(ReminderText.body(daysSinceLast: 90), "Last logged 90 days ago.")
        XCTAssertEqual(ReminderText.body(daysSinceLast: nil), "You haven't logged this yet.")
    }

    // MARK: - The server's summary

    func testTheServerHearsAboutTheSettingsOnlyWhenTheyChange() async throws {
        let account = Account()
        phone.reminders.time = ReminderTime(hour: 7, minute: 30)
        await phone.signIn(account)
        await phone.service.sync()
        XCTAssertEqual(phone.gateway.reminderProfiles, [
            ReminderProfile(isEnabled: true, hour: 7, timeZone: ReminderProfile.ianaName(.current)),
        ])

        phone.reminders.isEnabled = false
        phone.gateway.profileFailure = .offline
        await phone.service.sync()
        XCTAssertNil(phone.service.lastFailure, "a sync is still a sync without it")
        phone.gateway.profileFailure = nil
        await phone.service.sync()
        XCTAssertEqual(phone.gateway.reminderProfiles.last?.isEnabled, false)
        XCTAssertEqual(phone.gateway.reminderProfiles.count, 2)
    }

    func testOnlyIANATimeZonesAreSent() throws {
        func sent(_ zone: TimeZone) throws -> [String: Any] {
            let data = try JSONEncoder().encode(phone.reminders.profile(timeZone: zone))
            return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        }
        phone.reminders.time = ReminderTime(hour: 0, minute: 15)
        let named = try sent(try XCTUnwrap(TimeZone(identifier: "America/Chicago")))
        XCTAssertEqual(named["timezone"] as? String, "America/Chicago")
        XCTAssertEqual(named["reminder_hour"] as? Int, 0)
        XCTAssertEqual(named["reminders_enabled"] as? Bool, true)

        let offset = try sent(try XCTUnwrap(TimeZone(secondsFromGMT: -6 * 3600)))
        XCTAssertEqual(Set(offset.keys), ["reminder_hour", "reminders_enabled"], "the column stays as it was")
    }

    /// A change made without a connection isn't lost: the next sync that works takes it along.
    func testAChangeMadeOfflineIsSentLater() async throws {
        await phone.signIn(Account())
        phone.service.networkDidChange(isAvailable: false)
        phone.reminders.time = ReminderTime(hour: 21, minute: 0)
        await phone.service.sync()
        XCTAssertEqual(phone.gateway.reminderProfiles.map(\.hour), [9])
        phone.service.networkDidChange(isAvailable: true)
        await phone.service.sync()
        XCTAssertEqual(phone.gateway.reminderProfiles.map(\.hour), [9, 21])
    }

    func testAnotherAccountIsToldToo() async throws {
        await phone.signIn(Account())
        _ = await phone.service.signOut()
        await phone.signIn(Account())
        XCTAssertEqual(phone.gateway.reminderProfiles.count, 2)
    }

    func testSigningOutForgetsWhichTrackersWereMuted() async throws {
        await phone.signIn(Account())
        phone.reminders.mutedIds = [UUID()]
        phone.reminders.snoozes = [UUID(): Date()]
        _ = await phone.service.signOut()
        XCTAssertTrue(phone.reminders.mutedIds.isEmpty)
        XCTAssertTrue(phone.reminders.snoozes.isEmpty)
    }
}
