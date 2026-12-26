import XCTest
@testable import LastLogged

/// Every date here is in one fixed zone, so the results don't depend on where or when
/// the tests run.
final class ReminderPlanTests: XCTestCase {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar
    }()

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    private func tracker(every days: Int, last: Date?, created: Date? = nil, snoozed: Date? = nil) -> ReminderTracker {
        ReminderTracker(
            id: UUID(), name: "Oil Change", intervalDays: days, lastCompletedAt: last,
            createdAt: created ?? date(2026, 1, 1), snoozedUntil: snoozed
        )
    }

    private func reminders(
        _ tracker: ReminderTracker, now: Date, at time: ReminderTime = ReminderTime()
    ) -> [PlannedReminder] {
        ReminderPlan.reminders(for: tracker, time: time, now: now, calendar: calendar)
    }

    // MARK: - Text and dates agree

    func testTheTextCountsDaysUpToTheReminderAndNotUpToNow() throws {
        let now = date(2026, 1, 10)
        let first = try XCTUnwrap(reminders(tracker(every: 90, last: now), now: now).first)
        XCTAssertEqual(first.fireAt, date(2026, 4, 10, 9))
        XCTAssertEqual(first.daysSinceLast, 90)
    }

    func testEachRepeatHasItsOwnCount() {
        let now = date(2026, 1, 10)
        let all = reminders(tracker(every: 10, last: now), now: now)
        XCTAssertEqual(all.map(\.daysSinceLast), [10, 11, 12, 13, 14, 15, 16, 17, 24, 31, 38, 45])
        XCTAssertEqual(all[1].fireAt, date(2026, 1, 21, 9))
        XCTAssertEqual(Set(all.map(\.id)).count, all.count)
    }

    func testNeverLoggedCountsFromTheDayItWasCreated() throws {
        let item = tracker(every: 7, last: nil, created: date(2026, 1, 1, 22))
        let first = try XCTUnwrap(reminders(item, now: date(2026, 1, 2)).first)
        XCTAssertEqual(first.fireAt, date(2026, 1, 8, 9))
        XCTAssertNil(first.daysSinceLast)
    }

    // MARK: - Slots

    func testATimeThatHasPassedTodayRollsToTomorrow() throws {
        // Due today at 3 PM by the clock, with reminders at 9 AM: this never fired before.
        let item = tracker(every: 1, last: date(2026, 1, 9, 15))
        let first = try XCTUnwrap(reminders(item, now: date(2026, 1, 10, 10)).first)
        XCTAssertEqual(first.fireAt, date(2026, 1, 11, 9))
        XCTAssertEqual(first.daysSinceLast, 2)

        let early = try XCTUnwrap(reminders(item, now: date(2026, 1, 10, 8)).first)
        XCTAssertEqual(early.fireAt, date(2026, 1, 10, 9))
        XCTAssertEqual(early.daysSinceLast, 1)
    }

    func testMidnightIsATimeLikeAnyOther() throws {
        let item = tracker(every: 5, last: date(2026, 1, 1))
        let first = try XCTUnwrap(
            reminders(item, now: date(2026, 1, 2), at: ReminderTime(hour: 0, minute: 0)).first
        )
        XCTAssertEqual(first.fireAt, date(2026, 1, 6, 0))
    }

    func testLongOverdueRemindsOnceAWeek() {
        let item = tracker(every: 10, last: date(2026, 1, 1)) // due January 11
        let all = reminders(item, now: date(2026, 2, 20))
        XCTAssertEqual(all.prefix(3).map(\.fireAt), [date(2026, 2, 22, 9), date(2026, 3, 1, 9), date(2026, 3, 8, 9)])
        XCTAssertEqual(all.count, ReminderPlan.perTracker)
    }

    // MARK: - Clock changes

    func testTheTimeOfDayHoldsAcrossAClockChange() throws {
        // Clocks went forward on March 8, 2026 and go back on November 1.
        let spring = try XCTUnwrap(reminders(tracker(every: 30, last: date(2026, 3, 1)), now: date(2026, 3, 2)).first)
        XCTAssertEqual(spring.fireAt, date(2026, 3, 31, 9))
        XCTAssertEqual(spring.daysSinceLast, 30)
        let autumn = try XCTUnwrap(reminders(tracker(every: 30, last: date(2026, 10, 20)), now: date(2026, 10, 21)).first)
        XCTAssertEqual(autumn.fireAt, date(2026, 11, 19, 9))
        XCTAssertEqual(autumn.daysSinceLast, 30)
    }

    func testATimeSkippedByAClockChangeMovesToTheNextOneThatExists() throws {
        let item = tracker(every: 7, last: date(2026, 3, 1))
        let first = try XCTUnwrap(
            reminders(item, now: date(2026, 3, 2), at: ReminderTime(hour: 2, minute: 30)).first
        )
        XCTAssertEqual(first.fireAt, date(2026, 3, 8, 3))
    }

    // MARK: - Snooze

    func testASnoozeSkipsToItsDayAndThenCarriesOn() {
        let item = tracker(every: 10, last: date(2026, 1, 1), snoozed: date(2026, 1, 14, 0))
        let all = reminders(item, now: date(2026, 1, 12))
        XCTAssertEqual(all.prefix(2).map(\.fireAt), [date(2026, 1, 14, 9), date(2026, 1, 15, 9)])
    }

    func testASnoozeAddsADayTheWeeklyRhythmWouldSkip() {
        let item = tracker(every: 10, last: date(2026, 1, 1), snoozed: date(2026, 2, 20, 0))
        let all = reminders(item, now: date(2026, 2, 19))
        XCTAssertEqual(all.prefix(2).map(\.fireAt), [date(2026, 2, 20, 9), date(2026, 2, 22, 9)])
    }

    func testAReminderOnScreenIsStaleOnceLoggedOrSnoozed() {
        let now = date(2026, 1, 12)
        func asks(_ item: ReminderTracker) -> Bool { ReminderPlan.isAsking(item, now: now, calendar: calendar) }
        XCTAssertTrue(asks(tracker(every: 10, last: date(2026, 1, 1))))
        XCTAssertFalse(asks(tracker(every: 10, last: now)))
        XCTAssertFalse(asks(tracker(every: 10, last: date(2026, 1, 1), snoozed: date(2026, 1, 13, 0))))
        XCTAssertTrue(asks(tracker(every: 10, last: date(2026, 1, 1), snoozed: now)))
    }

    // MARK: - The 64 limit

    func testEveryTrackerGetsAPlaceBeforeAnyGetsASecond() {
        let now = date(2026, 1, 10)
        let trackers = (0..<40).map { tracker(every: 1 + $0 * 20, last: now) }
        let plan = ReminderPlan(trackers: trackers, time: ReminderTime(), now: now, calendar: calendar)
        XCTAssertEqual(plan.reminders.count, 64)
        XCTAssertEqual(Set(plan.reminders.map(\.trackerId)).count, 40)
        XCTAssertEqual(plan.waitingCount, 0)
        XCTAssertEqual(plan.reminders.map(\.fireAt), plan.reminders.map(\.fireAt).sorted())
    }

    func testMoreThan64TrackersKeepsTheSoonest() {
        let now = date(2026, 1, 10)
        let trackers = (1...70).map { tracker(every: $0, last: now) }
        let plan = ReminderPlan(trackers: trackers.shuffled(), time: ReminderTime(), now: now, calendar: calendar)
        XCTAssertEqual(plan.reminders.map(\.trackerId), trackers.prefix(64).map(\.id))
        XCTAssertEqual(plan.waitingCount, 6)
    }
}
