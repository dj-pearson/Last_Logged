import SwiftData
import XCTest
@testable import LastLogged

/// Whole sync passes between one or two phones and a fake server.
@MainActor
final class SyncEngineTests: XCTestCase {
    private var database: FakeDatabase!
    private let account = Account()

    override func setUp() async throws {
        database = FakeDatabase()
    }

    private func signedInPhone(seeded: Bool = true) async throws -> Phone {
        let phone = try Phone(database, seeded: seeded)
        await phone.signIn(account)
        XCTAssertNil(phone.service.lastFailure)
        return phone
    }

    private func logRow(_ trackerId: UUID, at seconds: TimeInterval) -> LogRow {
        LogRow(
            id: UUID(), userId: account.profileId, trackerItemId: trackerId,
            completedAt: Date(timeIntervalSince1970: seconds), notes: nil,
            clientUpdatedAt: Date(timeIntervalSince1970: seconds), updatedAt: nil, deletedAt: nil
        )
    }

    // MARK: - Last completed

    /// A first pass on a big account works out every tracker's date on the main thread.
    func testWorkingOutDatesForABigAccountStaysQuick() throws {
        let phone = try Phone(database)
        let category = try XCTUnwrap(phone.categories().first)
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        var expected: [UUID: Date] = [:]
        for index in 0..<200 {
            let tracker = TrackerItem(name: "Tracker \(index)", categoryId: category.id)
            phone.context.insert(tracker)
            for day in 0..<100 {
                let log = CompletionLog(trackerItemId: tracker.id, completedAt: start.addingTimeInterval(Double(day * 86_400 + index)))
                // The newest one was deleted, so it must not count.
                if day == 99 { log.deletedAt = log.completedAt } else { expected[tracker.id] = log.completedAt }
                phone.context.insert(log)
            }
        }
        try phone.context.save()
        let engine = SyncEngine(context: phone.context, backend: phone.gateway)
        let ids = Set(expected.keys)

        let began = Date()
        try engine.refreshLastCompleted(trackerIds: ids)
        let took = Date().timeIntervalSince(began)

        XCTAssertLessThan(took, 2, "200 trackers and 20,000 logs took \(took)s")
        for tracker in try phone.trackers() {
            XCTAssertEqual(tracker.lastCompletedAt, expected[tracker.id])
        }
    }

    // MARK: - Cursor

    func testReinstallBringsEverythingBack() async throws {
        let before = try await signedInPhone()
        let item = try before.addTracker("Oil")
        TrackerStore.logCompletion(for: item, in: before.context)
        await before.service.sync()

        // A fresh database, as after deleting and reinstalling the app.
        let after = try await signedInPhone()
        XCTAssertEqual(try after.trackers().map(\.name), ["Oil"])
        XCTAssertEqual(try after.logs().count, 1)
    }

    func testAFailedPullIsNotSkippedNextTime() async throws {
        let first = try await signedInPhone()
        let second = try await signedInPhone()
        let cursor = try SyncState.current(in: second.context).logCursor
        let item = try first.addTracker("Oil")
        TrackerStore.logCompletion(for: item, in: first.context)
        await first.service.sync()

        database.pullFailures[.logs] = [.permanent("http_400")]
        await second.service.sync()
        XCTAssertEqual(second.service.lastFailure, .permanent("http_400"))
        XCTAssertEqual(try SyncState.current(in: second.context).logCursor, cursor)
        XCTAssertNil(try SyncState.current(in: second.context).logCursor)
        XCTAssertEqual(try second.logs().count, 0)

        await second.service.sync()
        XCTAssertNil(second.service.lastFailure)
        XCTAssertEqual(try second.logs().count, 1)
    }

    func testCursorComesFromTheServersClock() async throws {
        // The server is a year behind this phone.
        let serverTime = Date().addingTimeInterval(-365 * 86400)
        database = FakeDatabase(clock: serverTime)
        let first = try await signedInPhone()
        _ = try first.addTracker("Oil")
        await first.service.sync()
        let second = try await signedInPhone()

        let cursor = try XCTUnwrap(SyncState.current(in: second.context).trackerCursor)
        XCTAssertEqual(cursor.timeIntervalSince(serverTime), 0, accuracy: 60)

        _ = try first.addTracker("Filter")
        await first.service.sync()
        await second.service.sync()
        XCTAssertEqual(Set(try second.trackers().map(\.name)), ["Oil", "Filter"])
    }

    func testPullsMoreRowsThanFitOnOnePage() async throws {
        let phone = try await signedInPhone()
        let item = try phone.addTracker("Vitamins")
        await phone.service.sync()
        try database.store((1...1201).map { logRow(item.id, at: Double($0) * 60) })

        await phone.service.sync()
        XCTAssertEqual(try phone.logs().count, 1201)
        XCTAssertEqual(item.lastCompletedAt, Date(timeIntervalSince1970: 1201 * 60))
    }

    // MARK: - What is sent

    func testOnlyTheNewLogIsSent() async throws {
        let phone = try await signedInPhone()
        let item = try phone.addTracker("Vitamins")
        for minute in 0..<500 {
            TrackerStore.logCompletion(for: item, at: Date(timeIntervalSinceNow: Double(-minute * 60)), in: phone.context)
        }
        await phone.service.sync()
        XCTAssertEqual(database.rows(.logs).count, 500)
        XCTAssertEqual(database.pushes.filter { $0.table == .logs }.map(\.ids.count), [200, 200, 100])

        database.resetCounters()
        let log = TrackerStore.logCompletion(for: item, in: phone.context)
        await phone.service.sync()
        XCTAssertEqual(database.pushes.filter { $0.table == .logs }.map(\.ids), [[log.id]])

        database.resetCounters()
        await phone.service.sync()
        XCTAssertTrue(database.pushes.isEmpty)
    }

    func testRemovingAReminderReachesTheServerAndStaysRemoved() async throws {
        let phone = try await signedInPhone()
        let item = try phone.addTracker("Oil", interval: 90)
        await phone.service.sync()
        XCTAssertEqual(database.row(.trackers, item.id)?["reminder_interval_days"] as? Int, 90)

        item.reminderIntervalDays = nil
        item.markEdited()
        await phone.service.sync()
        await phone.service.sync()
        XCTAssertTrue(database.row(.trackers, item.id)?["reminder_interval_days"] is NSNull)
        XCTAssertNil(item.reminderIntervalDays)
    }

    func testOneRefusedRowDoesNotBlockTheOthersOrRepeat() async throws {
        let phone = try await signedInPhone()
        let items = try (0..<5).map { try phone.addTracker("Tracker \($0)") }
        database.refusedIds = [items[2].id]
        await phone.service.sync()

        XCTAssertNil(phone.service.lastFailure)
        XCTAssertEqual(database.rows(.trackers).count, 4)
        XCTAssertEqual(items[2].syncStatus, .rejected)
        XCTAssertTrue(phone.service.isSignedIn)

        database.resetCounters()
        await phone.service.sync()
        XCTAssertTrue(database.pushes.isEmpty)

        // The next launch, or an edit, gives it another chance.
        database.refusedIds = []
        try TrackerStore.tidyAtLaunch(in: phone.context)
        await phone.service.sync()
        XCTAssertEqual(database.rows(.trackers).count, 5)
    }

    func testATransientFailureIsRetriedInTheSamePass() async throws {
        let phone = try await signedInPhone()
        _ = try phone.addTracker("Oil")
        database.pushFailures[.trackers] = [.transient("http_503"), .transient("http_503")]
        await phone.service.sync()
        XCTAssertNil(phone.service.lastFailure)
        XCTAssertEqual(database.rows(.trackers).count, 1)
    }

    // MARK: - Conflicts

    func testAnOlderEditDoesNotOverwriteANewerOne() async throws {
        let first = try await signedInPhone()
        let item = try first.addTracker("Oil")
        await first.service.sync()
        let second = try await signedInPhone()
        let copy = try XCTUnwrap(second.trackers().first)

        // The second phone edits first, but is offline until after the first.
        copy.name = "Older"
        copy.markEdited(now: Date(timeIntervalSinceNow: 10))
        item.name = "Newer"
        item.markEdited(now: Date(timeIntervalSinceNow: 20))
        await first.service.sync()
        await second.service.sync()
        await first.service.sync()

        XCTAssertEqual(database.row(.trackers, item.id)?["name"] as? String, "Newer")
        XCTAssertEqual(copy.name, "Newer")
        XCTAssertEqual(item.name, "Newer")
    }

    func testAnEditMadeDuringItsOwnPushStaysPending() async throws {
        let phone = try await signedInPhone()
        let item = try phone.addTracker("Oil")
        database.duringPush = { [database] table in
            guard table == .trackers else { return }
            database?.duringPush = nil
            item.name = "Oil and filter"
            item.markEdited()
        }
        await phone.service.sync()
        XCTAssertEqual(database.row(.trackers, item.id)?["name"] as? String, "Oil")
        XCTAssertEqual(item.syncStatus, .pending)
        XCTAssertEqual(phone.service.unsentCount, 1)

        await phone.service.sync()
        XCTAssertEqual(database.row(.trackers, item.id)?["name"] as? String, "Oil and filter")
        XCTAssertEqual(item.syncStatus, .synced)
    }

    func testLogsFromTwoPhonesBothCount() async throws {
        let first = try await signedInPhone()
        let item = try first.addTracker("Oil")
        await first.service.sync()
        let second = try await signedInPhone()
        let copy = try XCTUnwrap(second.trackers().first)

        let early = Date(timeIntervalSinceNow: -7200), late = Date(timeIntervalSinceNow: -3600)
        TrackerStore.logCompletion(for: item, at: late, in: first.context, now: Date(timeIntervalSinceNow: 1))
        // Edited later, but about an earlier completion.
        TrackerStore.logCompletion(for: copy, at: early, in: second.context, now: Date(timeIntervalSinceNow: 2))
        await first.service.sync()
        await second.service.sync()
        await first.service.sync()

        XCTAssertEqual(try first.logs().count, 2)
        XCTAssertEqual(try second.logs().count, 2)
        XCTAssertEqual(item.lastCompletedAt, SyncDate.truncated(late))
        XCTAssertEqual(copy.lastCompletedAt, SyncDate.truncated(late))
    }

    /// Logging changes nothing about the tracker itself, so it can't take back what
    /// another phone did to it earlier.
    func testALogDoesNotUndoARenameArchivingOrDeletionElsewhere() async throws {
        let first = try await signedInPhone()
        for name in ["Renamed", "Archived", "Deleted"] { _ = try first.addTracker(name) }
        await first.service.sync()
        let second = try await signedInPhone()
        func tracker(_ name: String, on phone: Phone) throws -> TrackerItem {
            try XCTUnwrap(phone.trackers().first { $0.name == name })
        }

        // Both offline. The logs come later than the edits.
        let edit = Date(timeIntervalSinceNow: 10), log = Date(timeIntervalSinceNow: 20)
        let renamed = try tracker("Renamed", on: first)
        renamed.name = "New name"
        renamed.markEdited(now: edit)
        TrackerStore.archive(try tracker("Archived", on: first), now: edit)
        try TrackerStore.deleteTracker(try tracker("Deleted", on: first), in: first.context, now: edit)
        for item in try second.trackers() {
            TrackerStore.logCompletion(for: item, in: second.context, now: log)
        }
        let undone = TrackerStore.logCompletion(for: try tracker("Renamed", on: second), in: second.context, now: log)
        try TrackerStore.deleteLog(undone, in: second.context, now: log)
        await first.service.sync()
        database.resetCounters()
        await second.service.sync()
        XCTAssertFalse(database.pushes.contains { $0.table == .trackers })
        await first.service.sync()

        for phone in [first, second] {
            XCTAssertEqual(Set(try phone.trackers().map(\.name)), ["New name", "Archived"])
            XCTAssertTrue(try tracker("Archived", on: phone).isArchived)
            for item in try phone.trackers() { XCTAssertNotNil(item.lastCompletedAt, item.name) }
            let export = try Backup.document(in: phone.context)
            XCTAssertEqual(export.completionLogs.count, 2, "none for the deleted tracker")
        }
        XCTAssertEqual(database.liveRows(.trackers).count, 2)
    }

    // MARK: - Deletions

    func testUndoReachesTheOtherPhone() async throws {
        let first = try await signedInPhone()
        let item = try first.addTracker("Oil")
        let log = TrackerStore.logCompletion(for: item, in: first.context)
        await first.service.sync()
        let second = try await signedInPhone()
        XCTAssertEqual(try second.logs().count, 1)

        try TrackerStore.deleteLog(log, in: first.context)
        await first.service.sync()
        await second.service.sync()
        XCTAssertEqual(try first.logs().count, 0)
        XCTAssertEqual(try second.logs().count, 0)
        XCTAssertNil(try second.trackers().first?.lastCompletedAt)
        XCTAssertNil(item.lastCompletedAt)

        try TrackerStore.tidyAtLaunch(in: first.context)
        XCTAssertEqual(try first.context.fetchCount(FetchDescriptor<CompletionLog>()), 0)
    }

    func testClearingEverythingLeavesCategoriesAndClearsTheOtherPhone() async throws {
        let first = try await signedInPhone()
        _ = try first.addTracker("Oil")
        await first.service.sync()
        let second = try await signedInPhone()

        try TrackerStore.deleteEverything(in: first.context)
        XCTAssertEqual(try first.categories().count, 6)
        await first.service.sync()
        await second.service.sync()
        XCTAssertEqual(try second.trackers().count, 0)
        XCTAssertEqual(try second.categories().count, 6)
    }

    // MARK: - Away for 90 days

    /// Two phones share "Oil" and "Filter", each logged once. While the second is away
    /// the first deletes "Oil", and the server forgets that it ever existed.
    private func phoneThatMissedADeletion(
        before change: (Phone) throws -> Void = { _ in }
    ) async throws -> (first: Phone, second: Phone) {
        let first = try await signedInPhone()
        for name in ["Oil", "Filter"] {
            TrackerStore.logCompletion(for: try first.addTracker(name), in: first.context)
        }
        await first.service.sync()
        let second = try await signedInPhone()
        XCTAssertEqual(try second.logs().count, 2)
        try change(second)
        try second.context.save()

        let oil = try XCTUnwrap(first.trackers().first { $0.name == "Oil" })
        try TrackerStore.deleteTracker(oil, in: first.context)
        await first.service.sync()
        database.purgeTombstones()
        return (first, second)
    }

    private func wasAway(_ phone: Phone, days: Double) throws {
        try SyncState.current(in: phone.context).lastSyncedAt = Date(timeIntervalSinceNow: -days * 86_400)
        try phone.context.save()
    }

    func testALongAbsenceDropsWhatTheServerHasForgotten() async throws {
        let (_, second) = try await phoneThatMissedADeletion()
        try wasAway(second, days: 91)
        database.resetCounters()
        await second.service.sync()

        XCTAssertNil(second.service.lastFailure)
        XCTAssertEqual(try second.trackers().map(\.name), ["Filter"])
        XCTAssertEqual(try second.logs().count, 1)
        XCTAssertEqual(try second.categories().count, 6)
        XCTAssertTrue(database.pushes.isEmpty, "nothing deleted is sent back")
        XCTAssertEqual(second.service.unsentCount, 0)
    }

    func testAShortAbsenceDropsNothing() async throws {
        let (_, second) = try await phoneThatMissedADeletion()
        try wasAway(second, days: 80)
        await second.service.sync()
        XCTAssertEqual(try second.trackers().count, 2)
    }

    func testAFailedResyncStartsOver() async throws {
        let (_, second) = try await phoneThatMissedADeletion()
        try wasAway(second, days: 91)
        database.pullFailures[.logs] = [.permanent("http_400")]
        await second.service.sync()
        XCTAssertEqual(try second.trackers().count, 2, "nothing is dropped on half the evidence")

        await second.service.sync()
        XCTAssertEqual(try second.trackers().map(\.name), ["Filter"])
    }

    func testUnsentWorkSurvivesALongAbsence() async throws {
        var forgottenLog: UUID?
        let (_, second) = try await phoneThatMissedADeletion { phone in
            let oil = try XCTUnwrap(phone.trackers().first { $0.name == "Oil" })
            let filter = try XCTUnwrap(phone.trackers().first { $0.name == "Filter" })
            forgottenLog = TrackerStore.logCompletion(for: oil, in: phone.context).id
            // Only the log is unsent, as when another phone has sent the tracker since.
            oil.syncStatus = .synced
            TrackerStore.logCompletion(for: filter, in: phone.context)
            _ = try phone.addTracker("Haircut")
        }
        try wasAway(second, days: 91)
        await second.service.sync()

        XCTAssertEqual(Set(try second.trackers().map(\.name)), ["Filter", "Haircut"])
        XCTAssertEqual(try second.logs().count, 2)
        XCTAssertEqual(database.liveRows(.trackers).count, 2)
        XCTAssertNil(database.row(.logs, try XCTUnwrap(forgottenLog)), "its tracker is gone")
        XCTAssertEqual(second.service.unsentCount, 0)
    }

    func testATrackerWhoseCategoryIsForgottenMovesToAnother() async throws {
        let first = try await signedInPhone()
        let attic = try TrackerStore.createCategory(
            name: "Attic", iconName: "house.fill", colorHex: "#1A8A7A", in: first.context
        )
        try first.context.save()
        await first.service.sync()
        let second = try await signedInPhone()
        let item = try second.addTracker("Dust")
        item.categoryId = attic.id
        try second.context.save()

        try TrackerStore.deleteCategory(attic, movingTrackersTo: try first.categories()[0], in: first.context)
        await first.service.sync()
        database.purgeTombstones()
        try wasAway(second, days: 91)
        await second.service.sync()

        XCTAssertEqual(try second.categories().count, 6)
        XCTAssertTrue(try second.categories().map(\.id).contains(item.categoryId))
        XCTAssertNotNil(database.row(.trackers, item.id))
    }

    // MARK: - Second device

    func testTwoFreshPhonesEndUpWithSixCategories() async throws {
        let first = try await signedInPhone()
        let second = try Phone(database)
        let starter = try second.addTracker("Water filter")
        await second.signIn(account)
        await first.service.sync()

        XCTAssertEqual(database.liveRows(.categories).count, 6)
        XCTAssertEqual(database.rows(.categories).count, 6, "local copies are never uploaded")
        for phone in [first, second] {
            let categories = Set(try phone.categories().map(\.id))
            XCTAssertEqual(categories.count, 6)
            XCTAssertTrue(try phone.trackers().allSatisfy { categories.contains($0.categoryId) })
        }
        XCTAssertNil(starter.deletedAt)
        XCTAssertEqual(try first.trackers().count, 1)
    }

    func testUntouchedStartersTheAccountAlreadyHasAreDropped() async throws {
        func addStarter(to phone: Phone, at index: Int) throws -> TrackerItem {
            let category = try phone.categories()[0]
            let name = CategoryTemplates.templates(for: category.name)[index].name
            let item = TrackerItem(name: name, categoryId: category.id)
            phone.context.insert(item)
            return item
        }
        let first = try Phone(database)
        _ = try addStarter(to: first, at: 0)
        _ = try addStarter(to: first, at: 1)
        await first.signIn(account)

        let second = try Phone(database)
        let untouched = try addStarter(to: second, at: 0)
        let used = try addStarter(to: second, at: 1)
        TrackerStore.logCompletion(for: used, in: second.context)
        await second.signIn(account)

        XCTAssertNil(database.row(.trackers, untouched.id))
        XCTAssertNotNil(database.row(.trackers, used.id), "it has history, so it is the user's")
        XCTAssertEqual(try second.trackers().count, 3)
    }

    // MARK: - Widget and notifications

    func testAWidgetLogIsSentWithItsTracker() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).sqlite")
        let app = try LocalStore.makeContainer(url: url)
        let gateway = FakeGateway(database: database)
        let service = SupabaseService(
            gateway: gateway, edge: EdgeFunctions(baseURL: nil),
            purchases: RevenueCatService(client: FakePurchases(), cache: CacheBox().cache),
            device: FakeDevice(), reminders: .scratch(), retry: instantRetry
        )
        try DataSeeder.seedDefaultCategoriesIfNeeded(modelContext: app.mainContext)
        service.start(container: app, monitorsNetwork: false)
        let item = TrackerItem(name: "Oil", categoryId: UUID())
        app.mainContext.insert(item)
        await service.handle(.signedIn(account.user))
        await service.sync()
        XCTAssertEqual(item.syncStatus, .synced)

        // The widget runs in another process with its own container.
        let widgetContainer = try LocalStore.makeContainer(url: url)
        let widget = ModelContext(widgetContainer)
        let copy = try XCTUnwrap(TrackerStore.tracker(id: item.id, in: widget))
        let log = TrackerStore.logCompletion(for: copy, in: widget)
        try widget.save()

        await service.sync()
        XCTAssertNotNil(database.row(.logs, log.id))
        XCTAssertEqual(
            database.row(.trackers, item.id)?["last_completed_at"] as? String,
            SyncDate.string(from: log.completedAt)
        )
        XCTAssertEqual(item.lastCompletedAt, log.completedAt)
        XCTAssertEqual(service.unsentCount, 0)
    }

    func testLoggingSomethingEarlierKeepsTheNewestDate() throws {
        let phone = try Phone(database)
        let item = try phone.addTracker("Oil")
        let now = Date()
        TrackerStore.logCompletion(for: item, at: now, in: phone.context)
        TrackerStore.logCompletion(for: item, at: now.addingTimeInterval(-86400), in: phone.context)
        XCTAssertEqual(item.lastCompletedAt, SyncDate.truncated(now))
    }

    func testWithoutAnAccountDeletedRowsAreReallyDeleted() throws {
        let phone = try Phone(database)
        let item = try phone.addTracker("Oil")
        TrackerStore.logCompletion(for: item, in: phone.context)
        try TrackerStore.deleteTracker(item, in: phone.context)
        try phone.context.save()
        XCTAssertEqual(try phone.context.fetchCount(FetchDescriptor<TrackerItem>()), 0)
        XCTAssertEqual(try phone.context.fetchCount(FetchDescriptor<CompletionLog>()), 0)
    }
}
