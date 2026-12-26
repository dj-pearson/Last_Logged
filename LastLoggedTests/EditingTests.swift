import SwiftData
import XCTest
@testable import LastLogged

/// Correcting history, the archive, categories and the user's own order.
@MainActor
final class EditingTests: XCTestCase {
    private var database: FakeDatabase!
    private var phone: Phone!
    private let day: TimeInterval = 86_400
    private let start = Date()

    override func setUp() async throws {
        database = FakeDatabase()
        phone = try Phone(database)
    }

    override func tearDown() async throws { phone = nil }

    private var context: ModelContext { phone.context }

    private func actions(_ toasts: ToastCenter = ToastCenter(staysUntilDismissed: { true })) -> TrackerActions {
        TrackerActions(
            context: context, toasts: toasts, activities: LiveActivityManager(host: FakeActivityHost()),
            didChange: phone.service.localDataChanged
        )
    }

    private func ago(_ days: Double) -> Date { SyncDate.truncated(start.addingTimeInterval(-days * day)) }

    // MARK: - History

    func testTheNewestRemainingLogDecides() throws {
        let item = try phone.addTracker("Oil Change", interval: 90)
        let actions = actions()
        let old = try XCTUnwrap(actions.log(item, at: ago(200)))
        let new = try XCTUnwrap(actions.log(item, at: ago(10), notes: "  5W-30  "))
        let detail = TrackerDetailViewModel(modelContext: context, item: item, isPremium: { false }, actions: actions)
        XCTAssertEqual(detail.completionLogs.first?.notes, "5W-30")
        XCTAssertEqual(item.lastCompletedAt, ago(10))

        // Moving the newest behind the other one makes the other one the last.
        XCTAssertTrue(actions.edit(new, completedAt: ago(300), notes: ""))
        XCTAssertEqual(item.lastCompletedAt, old.completedAt)
        XCTAssertNil(new.notes)
        XCTAssertEqual(detail.completionLogs.map(\.id), [old.id, new.id])

        actions.delete(old)
        XCTAssertEqual(item.lastCompletedAt, new.completedAt)
        XCTAssertEqual(detail.stats.total, 1)
        actions.toasts.undo()
        XCTAssertEqual(item.lastCompletedAt, ago(200))
        XCTAssertEqual(detail.completionLogs.count, 2)

        actions.delete(new)
        actions.delete(try XCTUnwrap(detail.completionLogs.first))
        XCTAssertNil(item.lastCompletedAt)
        XCTAssertEqual(detail.due.level, .overdue)
    }

    func testAnEditReachesTheOtherPhoneAndSoDoesUndoingADeletion() async throws {
        let account = Account()
        await phone.signIn(account)
        let other = try Phone(database)
        await other.signIn(account)
        let item = try phone.addTracker("Oil Change")
        let actions = actions()
        let log = try XCTUnwrap(actions.log(item, at: ago(5)))
        await phone.service.sync()
        await other.service.sync()

        actions.edit(log, completedAt: ago(8), notes: "New filter")
        await phone.service.sync()
        await other.service.sync()
        XCTAssertEqual(try other.logs().first?.notes, "New filter")
        XCTAssertEqual(try other.trackers().first?.lastCompletedAt, ago(8))

        actions.delete(log)
        await phone.service.sync()
        await other.service.sync()
        XCTAssertTrue(try other.logs().isEmpty)
        XCTAssertNil(try other.trackers().first?.lastCompletedAt)

        actions.toasts.undo()
        await phone.service.sync()
        await other.service.sync()
        XCTAssertEqual(try other.logs().map(\.id), [log.id])
        XCTAssertEqual(try other.trackers().first?.lastCompletedAt, ago(8))
    }

    func testStatsCountWhatTheFreePlanHides() throws {
        let item = try phone.addTracker("Walk", interval: 1)
        for days in 0..<15 { TrackerStore.logCompletion(for: item, at: ago(Double(days)), in: context) }
        try context.save()
        let detail = TrackerDetailViewModel(modelContext: context, item: item, isPremium: { false })
        XCTAssertEqual(detail.completionLogs.count, 10)
        XCTAssertEqual(detail.hiddenLogCount, 5)
        XCTAssertEqual(detail.stats.total, 15)
        XCTAssertEqual(detail.stats.streak, 15)
    }

    func testMilestonesAreMentionedAndUndoTakesTheLogBack() throws {
        let item = try phone.addTracker("Haircut")
        let actions = actions()
        actions.log(item)
        XCTAssertEqual(actions.toasts.current?.message, "Logged Haircut")
        actions.log(item)
        actions.log(item)
        XCTAssertEqual(actions.toasts.current?.message, "Logged! That makes 3 times.")
        XCTAssertEqual(actions.toasts.current?.kind, .milestone)
        actions.toasts.undo()
        XCTAssertEqual(try phone.logs().count, 2)
        XCTAssertNil(actions.toasts.current)
    }

    // MARK: - Archive

    func testArchivingCanBeUndoneEvenOverTheLimit() throws {
        for index in 0..<7 { _ = try phone.addTracker("Tracker \(index)") }
        let home = HomeViewModel(modelContext: context, isPremium: { false }, actions: actions())
        let item = home.trackerItems[0]
        home.actions.archive(item)
        XCTAssertEqual(home.trackerItems.count, 6)
        home.actions.toasts.undo()
        XCTAssertEqual(home.trackerItems.count, 7)
        XCTAssertFalse(item.isArchived)
    }

    func testTheArchiveRestoresWithinThePlanAndDeletesForGood() throws {
        let kept = try phone.addTracker("Kept"), gone = try phone.addTracker("Gone")
        TrackerStore.logCompletion(for: gone, in: context)
        for item in [kept, gone] { TrackerStore.archive(item) }
        for index in 0..<5 { _ = try phone.addTracker("Active \(index)") }
        var isPremium = false
        let archive = ArchiveViewModel(modelContext: context, isPremium: { isPremium })
        XCTAssertEqual(archive.items.map(\.name), ["Gone", "Kept"])

        archive.restore(kept)
        XCTAssertTrue(archive.needsPremium)
        XCTAssertTrue(kept.isArchived)
        isPremium = true
        archive.restore(kept)
        XCTAssertFalse(kept.isArchived)
        archive.deletePermanently(gone)
        XCTAssertTrue(archive.items.isEmpty)
        XCTAssertTrue(try phone.logs().isEmpty)
        XCTAssertNil(archive.lastError)
    }

    // MARK: - Categories

    func testCategoryNamesAreUniqueAndNotEmpty() throws {
        let categories = CategoriesViewModel(modelContext: context)
        XCTAssertNil(categories.save(nil, name: " Garden ", iconName: "leaf.fill", colorHex: "#2ECC71"))
        XCTAssertEqual(categories.categories.last?.name, "Garden")
        XCTAssertEqual(categories.save(nil, name: "gArDen", iconName: "leaf.fill", colorHex: "#2ECC71"), "You already have a category with this name.")
        XCTAssertEqual(categories.save(nil, name: " \u{200B} ", iconName: "leaf.fill", colorHex: "#2ECC71"), "Give the category a name.")
        XCTAssertEqual(categories.categories.count, 7)

        let garden = try XCTUnwrap(categories.categories.last)
        XCTAssertNil(categories.save(garden, name: "Garden", iconName: "leaf.fill", colorHex: "#E74C3C"))
        XCTAssertEqual(garden.colorHex, "#E74C3C")
        XCTAssertNotNil(categories.save(garden, name: "Pet Care", iconName: "leaf.fill", colorHex: "#E74C3C"))
        XCTAssertEqual(garden.name, "Garden")
    }

    func testDeletingACategoryMovesItsTrackersOnEveryPhone() async throws {
        let account = Account()
        await phone.signIn(account)
        let item = try phone.addTracker("Oil Change"), archived = try phone.addTracker("Old Car")
        TrackerStore.archive(archived)
        try context.save()
        let categories = CategoriesViewModel(modelContext: context)
        let doomed = try XCTUnwrap(categories.categories.first), target = categories.categories[2]
        XCTAssertEqual(categories.trackerCounts[doomed.id], 2)
        let doomedId = doomed.id
        categories.delete(doomed, movingTrackersTo: target)
        XCTAssertNil(categories.lastError)
        XCTAssertEqual([item.categoryId, archived.categoryId], [target.id, target.id])
        XCTAssertEqual(categories.categories.count, 5)

        await phone.service.sync()
        let other = try Phone(database)
        await other.signIn(account)
        XCTAssertFalse(try other.categories().contains { $0.id == doomedId })
        XCTAssertEqual(try other.trackers().map(\.categoryId), [target.id, target.id])
    }

    func testTheLastCategoryStays() throws {
        let categories = CategoriesViewModel(modelContext: context)
        let first = categories.categories[0]
        categories.delete(first, movingTrackersTo: nil)
        XCTAssertNotNil(categories.lastError)
        XCTAssertEqual(categories.categories.count, 6)
    }

    // MARK: - Order

    func testTheOrderSyncsAndOnlyMovedRowsAreSent() async throws {
        let account = Account()
        await phone.signIn(account)
        let category = try XCTUnwrap(phone.categories().first)
        try TrackerStore.createTrackers(
            ["A", "B", "C", "D"].map { .init(name: $0, categoryId: category.id, reminderIntervalDays: nil, iconName: "star.fill") },
            isPremium: true, in: context
        )
        try context.save()
        await phone.service.sync()
        database.resetCounters()

        let defaults = UserDefaults(suiteName: "home-\(UUID().uuidString)")!
        let home = HomeViewModel(modelContext: context, defaults: defaults, actions: actions())
        XCTAssertFalse(home.canReorder)
        home.sort = .manual
        home.move(in: home.sections[0], from: IndexSet(integer: 2), to: 1)
        XCTAssertEqual(home.sections[0].items.map(\.name), ["A", "C", "B", "D"])
        await phone.service.sync()
        XCTAssertEqual(database.pushes.flatMap(\.ids).count, 2)

        let other = try Phone(database)
        await other.signIn(account)
        XCTAssertEqual(try other.trackers().map(\.name), ["A", "C", "B", "D"])

        // The same by VoiceOver, one step at a time.
        let group = home.sections[0]
        XCTAssertNil(home.moveAction(group.items[0], in: group, by: -1))
        home.moveAction(group.items[0], in: group, by: 1)?()
        XCTAssertEqual(home.sections[0].items.map(\.name), ["C", "A", "B", "D"])
        // Nothing can be dragged while rows are hidden.
        home.query = "a"
        XCTAssertFalse(home.canReorder)
    }

    func testTheChosenOrderAndFilterAreRemembered() {
        let defaults = UserDefaults(suiteName: "home-\(UUID().uuidString)")!
        let home = HomeViewModel(modelContext: context, defaults: defaults)
        XCTAssertEqual(home.sort, .mostOverdue)
        home.sort = .name
        home.filter = .dueSoon
        let again = HomeViewModel(modelContext: context, defaults: defaults)
        XCTAssertEqual(again.sort, .name)
        XCTAssertEqual(again.filter, .dueSoon)
    }

    // MARK: - Widget and Shortcuts

    func testWidgetsCanShowOneCategoryOrOneTracker() throws {
        let categories = try phone.categories()
        let made = try TrackerStore.createTrackers(
            [
                .init(name: "Oil Change", categoryId: categories[0].id, reminderIntervalDays: 90, iconName: "car.fill"),
                .init(name: "Brakes", categoryId: categories[0].id, reminderIntervalDays: 90, iconName: "car.fill"),
                .init(name: "Haircut", categoryId: categories[1].id, reminderIntervalDays: nil, iconName: "scissors"),
            ],
            isPremium: true, in: context
        )
        TrackerStore.logCompletion(for: made[0], at: ago(10), in: context)
        func names(_ scope: WidgetDataProvider.Scope, count: Int = 5) throws -> [String] {
            try WidgetDataProvider.items(in: context, count: count, scope: scope, now: Date()).map(\.name)
        }
        XCTAssertEqual(try names(.all), ["Brakes", "Oil Change", "Haircut"])
        XCTAssertEqual(try names(.all, count: 1), ["Brakes"])
        XCTAssertEqual(try names(.category(categories[0].id)), ["Brakes", "Oil Change"])
        XCTAssertEqual(try names(.tracker(made[2].id)), ["Haircut"])
        XCTAssertEqual(try names(.tracker(UUID())), [])
    }

    func testShortcutsFindTrackersAndLogThem() async throws {
        let item = try phone.addTracker("Dog Walk")
        _ = try phone.addTracker("Walk")
        TrackerStore.archive(try phone.addTracker("Walkman Batteries"))
        let trackers = try EntityStore.trackers(in: context)
        XCTAssertEqual(trackers.map(\.name), ["Dog Walk", "Walk"])
        XCTAssertEqual(EntityStore.matching(" walk", in: trackers).map(\.name), ["Walk", "Dog Walk"])

        let reminders = NotificationService(center: FakeReminderCenter(), preferences: .scratch())
        let logged = try await LogTrackerIntent.log(item.id, in: context, reminders: reminders)
        XCTAssertTrue(logged)
        XCTAssertEqual(try phone.logs().count, 1)
        let missing = try await LogTrackerIntent.log(UUID(), in: context, reminders: reminders)
        XCTAssertFalse(missing)
    }
}

/// Whether leaving a form would lose something, so a swipe down asks first.
final class FormDraftTests: XCTestCase {
    private let month = ReminderInterval(value: 1, unit: .months)

    private func tracker(
        name: String = "", category: UUID? = nil, hasReminder: Bool = true,
        reminder: ReminderInterval? = nil, icon: String = "star"
    ) -> FormDraft.Tracker {
        FormDraft.Tracker(name: name, categoryId: category, hasReminder: hasReminder, reminder: reminder ?? month, iconName: icon)
    }

    func testAnUntouchedFormHasNoChanges() {
        let original = tracker()
        XCTAssertFalse(FormDraft.hasChanges(from: original, to: tracker()))
        XCTAssertFalse(FormDraft.hasChanges(from: nil, to: tracker(name: "Oil")), "not yet known what it started with")
    }

    func testTypingANameIsAChange() {
        XCTAssertTrue(FormDraft.hasChanges(from: tracker(), to: tracker(name: "Oil")))
        XCTAssertFalse(FormDraft.hasChanges(from: tracker(), to: tracker(name: "   ")), "only spaces would not be saved")
        XCTAssertFalse(FormDraft.hasChanges(from: tracker(name: "Oil"), to: tracker(name: "Oil ")))
    }

    func testEachFieldOfATrackerCounts() {
        let original = tracker(name: "Oil")
        XCTAssertTrue(FormDraft.hasChanges(from: original, to: tracker(name: "Oil", category: UUID())))
        XCTAssertTrue(FormDraft.hasChanges(from: original, to: tracker(name: "Oil", hasReminder: false)))
        XCTAssertTrue(FormDraft.hasChanges(from: original, to: tracker(name: "Oil", reminder: ReminderInterval(value: 2, unit: .months))))
        XCTAssertTrue(FormDraft.hasChanges(from: original, to: tracker(name: "Oil", icon: "car.fill")))
    }

    func testAHiddenReminderIsNotAChange() {
        let off = tracker(hasReminder: false)
        XCTAssertFalse(FormDraft.hasChanges(from: off, to: tracker(hasReminder: false, reminder: ReminderInterval(value: 3, unit: .weeks))))
    }

    func testNotesAndDateOfALog() {
        let now = Date()
        let original = FormDraft.Log(completedAt: now, notes: "")
        XCTAssertFalse(FormDraft.hasChanges(from: original, to: FormDraft.Log(completedAt: now, notes: " \n")))
        XCTAssertTrue(FormDraft.hasChanges(from: original, to: FormDraft.Log(completedAt: now, notes: "Brand X")))
        XCTAssertTrue(FormDraft.hasChanges(from: original, to: FormDraft.Log(completedAt: now.addingTimeInterval(-86_400), notes: "")))
    }

    func testCategoryColorsCompareWithoutCase() {
        let original = FormDraft.Category(name: "Garden", iconName: "leaf.fill", colorHex: "#4a90d9")
        XCTAssertFalse(FormDraft.hasChanges(from: original, to: FormDraft.Category(name: "Garden", iconName: "leaf.fill", colorHex: "#4A90D9")))
        XCTAssertTrue(FormDraft.hasChanges(from: original, to: FormDraft.Category(name: "Garden", iconName: "leaf.fill", colorHex: "#E74C3C")))
        XCTAssertTrue(FormDraft.hasChanges(from: original, to: FormDraft.Category(name: "Yard", iconName: "leaf.fill", colorHex: "#4A90D9")))
    }
}
