import SwiftData
import XCTest
@testable import LastLogged

@MainActor
final class TrackerLimitTests: XCTestCase {
    private var phone: Phone!
    private var isPremium = false

    override func setUp() async throws {
        phone = try Phone(FakeDatabase())
        isPremium = false
    }

    override func tearDown() async throws {
        phone = nil
    }

    private var context: ModelContext { phone.context }

    private func new(_ count: Int) throws -> [TrackerStore.NewTracker] {
        let category = try XCTUnwrap(phone.categories().first).id
        return (0..<count).map {
            TrackerStore.NewTracker(name: "New \($0)", categoryId: category, reminderIntervalDays: 30, iconName: "star.fill")
        }
    }

    private func home() -> HomeViewModel {
        HomeViewModel(modelContext: context, isPremium: { [unowned self] in isPremium })
    }

    // MARK: - The table

    func testRoomAtTheBoundary() {
        XCTAssertEqual(FreeTierLimits.room(active: 4, isPremium: false), 1)
        XCTAssertEqual(FreeTierLimits.room(active: 5, isPremium: false), 0)
        XCTAssertEqual(FreeTierLimits.room(active: 9, isPremium: false), 0, "over the limit after a downgrade")
        XCTAssertNil(FreeTierLimits.room(active: 9, isPremium: true))
        XCTAssertTrue(FreeTierLimits.allows(adding: 1, active: 4, isPremium: false))
        XCTAssertFalse(FreeTierLimits.allows(adding: 2, active: 4, isPremium: false))
        XCTAssertTrue(FreeTierLimits.allows(adding: 200, active: 4, isPremium: true))
    }

    // MARK: - Every way in

    func testTheFifthTrackerFitsAndTheSixthDoesNot() throws {
        try TrackerStore.createTrackers(new(5), isPremium: false, in: context)
        try context.save()
        XCTAssertThrowsError(try TrackerStore.createTrackers(new(1), isPremium: false, in: context)) {
            XCTAssertTrue($0 is TrackerLimitReached)
        }
        XCTAssertEqual(try phone.trackers().count, 5)
        try TrackerStore.createTrackers(new(1), isPremium: true, in: context)
        XCTAssertEqual(try phone.trackers().count, 6)
    }

    func testABatchThatDoesNotFitAddsNothing() throws {
        let home = home()
        XCTAssertEqual(home.create(try new(4)), .created)
        XCTAssertEqual(home.create(try new(3)), .limitReached)
        XCTAssertEqual(home.trackerItems.count, 4)
        XCTAssertEqual(home.room, 1)
        XCTAssertTrue(home.canCreateTracker)

        isPremium = true
        XCTAssertEqual(home.create(try new(3)), .created)
        XCTAssertEqual(home.trackerItems.count, 7)

        // Back on Free: everything stays, and can still be logged.
        isPremium = false
        XCTAssertFalse(home.canCreateTracker)
        XCTAssertEqual(home.trackerItems.count, 7)
        home.logCompletion(for: home.trackerItems[6])
        XCTAssertEqual(try phone.logs().count, 1)
    }

    func testArchivingMakesRoomAndRestoringNeedsIt() throws {
        let items = try TrackerStore.createTrackers(new(5), isPremium: false, in: context)
        TrackerStore.archive(items[0])
        try context.save()
        let extra = try TrackerStore.createTrackers(new(1), isPremium: false, in: context)
        try context.save()
        XCTAssertThrowsError(try TrackerStore.restore(items[0], isPremium: false, in: context))
        XCTAssertTrue(items[0].isArchived)

        TrackerStore.archive(extra[0])
        try context.save()
        try TrackerStore.restore(items[0], isPremium: false, in: context)
        XCTAssertFalse(items[0].isArchived)
    }

    func testNewTrackersGoToTheEndOfTheirCategory() throws {
        let first = try TrackerStore.createTrackers(new(2), isPremium: false, in: context)
        try context.save()
        let second = try TrackerStore.createTrackers(new(2), isPremium: false, in: context)
        XCTAssertEqual((first + second).map(\.sortOrder), [0, 1, 2, 3])
    }

    // MARK: - Onboarding

    private func onboarding(_ context: ModelContext) -> (OnboardingViewModel, UserDefaults) {
        let defaults = UserDefaults(suiteName: "onboarding-\(UUID().uuidString)")!
        return (
            OnboardingViewModel(modelContext: context, defaults: defaults, isPremium: { [unowned self] in isPremium }),
            defaults
        )
    }

    func testOnboardingHasStartersEvenIfItOpensBeforeAnythingWasSeeded() throws {
        let empty = try Phone(FakeDatabase(), seeded: false)
        XCTAssertEqual(try empty.categories().count, 0)
        let (viewModel, _) = onboarding(empty.context)
        XCTAssertEqual(viewModel.groups.count, 6)
        XCTAssertTrue(viewModel.selectedIds.isEmpty)
    }

    func testOnboardingStopsAtTheFreeLimitAndCreatesWhatWasPicked() throws {
        let (viewModel, defaults) = onboarding(context)
        let starters = viewModel.groups.flatMap(\.starters)
        starters.prefix(7).forEach(viewModel.toggle)
        XCTAssertEqual(viewModel.selectedIds.count, FreeTierLimits.maxTrackers)
        XCTAssertFalse(viewModel.canToggle(starters[5]))
        XCTAssertTrue(viewModel.canToggle(starters[0]), "a picked one can be put back")

        viewModel.toggle(starters[0])
        viewModel.toggle(starters[6])
        viewModel.completeOnboarding()
        XCTAssertEqual(
            Set(try phone.trackers().map(\.name)), Set((Array(starters[1...4]) + [starters[6]]).map(\.name))
        )
        XCTAssertTrue(defaults.bool(forKey: "onboardingCompleted"))
    }

    func testOnboardingWithNothingPickedStillFinishes() throws {
        let (viewModel, defaults) = onboarding(context)
        viewModel.completeOnboarding()
        XCTAssertTrue(try phone.trackers().isEmpty)
        XCTAssertTrue(defaults.bool(forKey: "onboardingCompleted"))
    }

    func testPremiumPicksAsManyAsItLikes() throws {
        isPremium = true
        let (viewModel, _) = onboarding(context)
        XCTAssertNil(viewModel.limit)
        viewModel.groups.flatMap(\.starters).prefix(9).forEach(viewModel.toggle)
        viewModel.completeOnboarding()
        XCTAssertEqual(try phone.trackers().count, 9)
    }

    // MARK: - History

    func testBuyingPremiumShowsTheHiddenHistoryAtOnce() throws {
        let item = try phone.addTracker("Oil Change")
        for day in 0..<13 {
            TrackerStore.logCompletion(for: item, at: Date().addingTimeInterval(-Double(day) * 86_400), in: context)
        }
        try context.save()
        let detail = TrackerDetailViewModel(modelContext: context, item: item, isPremium: { [unowned self] in isPremium })
        XCTAssertEqual(detail.completionLogs.count, 10)
        XCTAssertEqual(detail.hiddenLogCount, 3)
        isPremium = true
        XCTAssertEqual(detail.completionLogs.count, 13)
        XCTAssertEqual(detail.hiddenLogCount, 0)
    }
}
