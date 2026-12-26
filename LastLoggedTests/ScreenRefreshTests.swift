import SwiftData
import XCTest
@testable import LastLogged

/// Screens follow the store, whoever changed it.
@MainActor
final class ScreenRefreshTests: XCTestCase {
    private var database: FakeDatabase!
    private var phone: Phone!

    override func setUp() async throws {
        database = FakeDatabase()
        phone = try Phone(database)
    }

    override func tearDown() async throws {
        phone = nil
    }

    func testHomeAndDetailSeeALogMadeSomewhereElse() throws {
        let item = try phone.addTracker("Oil Change")
        let home = HomeViewModel(modelContext: phone.context)
        let detail = TrackerDetailViewModel(modelContext: phone.context, item: item)
        XCTAssertNil(home.trackerItems.first?.lastCompletedAt)

        TrackerStore.logCompletion(for: item, in: phone.context)
        try phone.context.save()
        phone.service.localDataChanged()
        XCTAssertNotNil(home.trackerItems.first?.lastCompletedAt)
        XCTAssertEqual(detail.completionLogs.count, 1)
    }

    func testASyncBringsAnotherPhonesTrackersToAnOpenHome() async throws {
        let account = Account()
        let other = try Phone(database)
        await other.signIn(account)
        _ = try other.addTracker("Haircut")
        await other.service.sync()

        await phone.signIn(account)
        let home = HomeViewModel(modelContext: phone.context)
        XCTAssertEqual(home.trackerItems.map(\.name), ["Haircut"])
        _ = try other.addTracker("Oil Change")
        await other.service.sync()
        await phone.service.sync()
        XCTAssertEqual(Set(home.trackerItems.map(\.name)), ["Haircut", "Oil Change"])
    }

    /// Used to stop the app: the screens assumed every announcement came on the main thread.
    func testAChangeAnnouncedOffTheMainThreadReachesTheScreens() async throws {
        let home = HomeViewModel(modelContext: phone.context)
        _ = try phone.addTracker("Oil Change")
        XCTAssertTrue(home.trackerItems.isEmpty)

        await withCheckedContinuation { done in
            DispatchQueue.global().async {
                NotificationCenter.default.post(name: .localDataDidChange, object: nil)
                done.resume()
            }
        }
        for _ in 0..<200 where home.trackerItems.isEmpty {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(home.trackerItems.map(\.name), ["Oil Change"])
    }

    func testEveryWriteReloadsTheWidget() throws {
        let before = phone.device.widgetReloads
        phone.service.localDataChanged()
        XCTAssertEqual(phone.device.widgetReloads, before + 1)
    }

    func testClearingEverythingLeavesCategoriesReadyToUse() throws {
        let item = try phone.addTracker("Oil Change")
        TrackerStore.logCompletion(for: item, in: phone.context)
        try phone.context.save()
        let home = HomeViewModel(modelContext: phone.context, isPremium: { false })
        let detail = TrackerDetailViewModel(modelContext: phone.context, item: item)
        SettingsViewModel(modelContext: phone.context).clearAllData()

        XCTAssertTrue(home.trackerItems.isEmpty)
        XCTAssertTrue(detail.isGone)
        XCTAssertEqual(home.categories.count, 6)
        let category = try XCTUnwrap(home.categories.first)
        XCTAssertEqual(
            home.createItem(name: "Again", categoryId: category.id, reminderIntervalDays: 7, iconName: "star.fill"),
            .created
        )
        XCTAssertEqual(home.trackerItems.map(\.name), ["Again"])
    }

    func testATrackerWithoutItsCategoryIsStillListed() throws {
        let item = try phone.addTracker("Oil Change")
        item.categoryId = UUID()
        _ = try phone.addTracker("Haircut")
        try phone.context.save()
        let home = HomeViewModel(modelContext: phone.context)
        XCTAssertEqual(home.groups.count, 2)
        XCTAssertNil(home.groups.last?.category)
        XCTAssertEqual(home.groups.last?.items.map(\.name), ["Oil Change"])
        XCTAssertEqual(home.groups.flatMap(\.items).count, 2)
    }

    func testMissingCategoriesCanBeBroughtBack() throws {
        let empty = try Phone(FakeDatabase(), seeded: false)
        let home = HomeViewModel(modelContext: empty.context)
        XCTAssertTrue(home.categories.isEmpty)
        home.restoreDefaultCategories()
        XCTAssertEqual(home.categories.count, 6)
    }
}
