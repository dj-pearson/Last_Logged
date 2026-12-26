import Sentry
import SwiftUI
import XCTest
@testable import LastLogged

final class DisplayLogicTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Chicago")!
        return calendar
    }()

    private func date(_ day: Int, _ hour: Int = 12, month: Int = 6) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))!
    }

    private func due(_ last: Date?, every days: Int?, at now: Date) -> DueStatus {
        DueStatus(lastCompletedAt: last, intervalDays: days, now: now, calendar: calendar)
    }

    // MARK: - Due

    func testTheTextCountsCalendarDays() {
        let last = date(1, 22)
        XCTAssertEqual(due(last, every: 10, at: date(2, 1)).text, "Due in 9 days")
        XCTAssertEqual(due(last, every: 10, at: date(9, 1)).text, "Due in 2 days")
        XCTAssertEqual(due(last, every: 10, at: date(10, 1)).text, "Due tomorrow")
        XCTAssertEqual(due(last, every: 10, at: date(11, 1)).text, "Due today")
        XCTAssertEqual(due(last, every: 10, at: date(11, 23)).text, "Due today")
        XCTAssertEqual(due(last, every: 10, at: date(12, 1)).text, "1 day overdue")
        XCTAssertEqual(due(last, every: 10, at: date(20, 1)).text, "9 days overdue")
        XCTAssertEqual(due(last, every: 10, at: date(20)).dueOn, calendar.startOfDay(for: date(11)))
    }

    func testTheLevelAgreesWithTheText() {
        let last = date(1, 22)
        XCTAssertEqual(due(last, every: 10, at: date(5)).level, .onSchedule)
        XCTAssertEqual(due(last, every: 10, at: date(9, 23)).level, .approaching)
        XCTAssertEqual(due(last, every: 10, at: date(11, 1)).level, .approaching)
        XCTAssertEqual(due(last, every: 10, at: date(11, 23)).level, .overdue)
        // The next calendar day is late, even before the hour of the last log.
        XCTAssertEqual(due(last, every: 10, at: date(12, 1)).level, .overdue)
        // Every level has a different icon: color is never alone.
        let levels = [date(5), date(10), date(20)].map { due(last, every: 10, at: $0).icon }
        XCTAssertEqual(Set(levels + [due(last, every: nil, at: last).icon]).count, 4)
    }

    func testNeverLoggedAndNoReminder() {
        XCTAssertEqual(due(nil, every: 10, at: date(1)).text, "Due for its first log")
        XCTAssertEqual(due(nil, every: 10, at: date(1)).level, .overdue)
        XCTAssertEqual(due(date(1), every: nil, at: date(2)).text, "No reminder")
        XCTAssertNil(due(date(1), every: nil, at: date(2)).dueOn)
    }

    func testClockChangesDoNotMoveTheDueDay() {
        // Clocks go forward on March 8, 2026 in Chicago.
        let status = due(date(7, 23, month: 3), every: 2, at: date(9, 0, month: 3))
        XCTAssertEqual(status.text, "Due today")
        XCTAssertEqual(due(date(7, 23, month: 3), every: 2, at: date(10, 0, month: 3)).text, "1 day overdue")
    }

    func testElapsedText() {
        XCTAssertEqual(ElapsedText.string(since: nil), "Never logged")
        XCTAssertEqual(ElapsedText.string(since: date(1), now: date(1).addingTimeInterval(20)), "Just now")
        XCTAssertEqual(ElapsedText.string(since: date(1), now: date(4)), "3 days ago")
    }

    // MARK: - Intervals

    func testIntervalsPickTheLargestExactUnit() {
        XCTAssertEqual(ReminderInterval.text(days: 1), "Every day")
        XCTAssertEqual(ReminderInterval.text(days: 14), "Every 2 weeks")
        XCTAssertEqual(ReminderInterval.text(days: 90), "Every 3 months")
        XCTAssertEqual(ReminderInterval.text(days: 365), "Every year")
        XCTAssertEqual(ReminderInterval.text(days: 730), "Every 2 years")
        XCTAssertEqual(ReminderInterval.text(days: 45), "Every 45 days")
        XCTAssertEqual(ReminderInterval.text(days: nil), "No reminder")
        XCTAssertEqual(ReminderInterval.text(days: 0), "No reminder")
    }

    func testIntervalsStayBetweenOneDayAndTenYears() {
        XCTAssertEqual(ReminderInterval(value: 0, unit: .weeks).days, 7)

        // What a text field shows and hands back, key by key.
        var typed = ReminderInterval(value: 3, unit: .days)
        XCTAssertEqual(typed.typedValue, "3")
        typed.typedValue = ""
        XCTAssertEqual(typed.value, 0)
        XCTAssertEqual(typed.typedValue, "")
        typed.typedValue = "4x5"
        XCTAssertEqual(typed.days, 45)
        typed.typedValue = "\u{0661}\u{0662}" // 12 on an Arabic keyboard
        XCTAssertEqual(typed.days, 12)
        typed.typedValue = "99999999999999999999"
        XCTAssertEqual(typed.days, 3650)
        XCTAssertEqual(ReminderInterval(value: -3, unit: .days).days, 1)
        XCTAssertEqual(ReminderInterval(value: 9_999_999_999_999_999, unit: .years).days, 3650)
        XCTAssertEqual(ReminderInterval(value: 200, unit: .months).days, 3630)
        XCTAssertEqual(ReminderInterval(value: 3650, unit: .days).days, 3650)
        for days in 1...3650 { XCTAssertEqual(ReminderInterval(days: days).days, days) }
    }

    // MARK: - Icons

    func testEveryIconHasASymbolAndAName() {
        let icons = TrackerIcon.groups.flatMap(\.icons)
        XCTAssertEqual(Set(icons.map(\.symbol)).count, icons.count)
        XCTAssertEqual(Set(icons.map(\.name)).count, icons.count, "two icons sound the same")
        for icon in icons {
            XCTAssertNotNil(UIImage(systemName: SymbolName.drawable(icon.symbol)), "\(icon.symbol) doesn't exist")
            XCTAssertFalse(icon.name.contains("."), icon.name)
        }
        for template in CategoryTemplates.templates.values.flatMap({ $0 }) {
            XCTAssertNotEqual(TrackerIcon.name(for: template.iconName), "Custom icon", template.iconName)
        }
        // Only the fallback itself may look like the fallback.
        XCTAssertEqual(icons.filter { SymbolName.drawable($0.symbol) == SymbolName.fallback }.map(\.symbol), [SymbolName.fallback])
        XCTAssertEqual(TrackerIcon.name(for: "from.the.future"), "Custom icon")
        XCTAssertEqual(SymbolName.drawable("from.the.future"), SymbolName.fallback)
    }

    // MARK: - Contrast

    func testUrgencyTextCanBeRead() {
        for level in [UrgencyLevel.onSchedule, .approaching, .overdue, .neutral] {
            let color = Palette.urgency(level)
            for surface in [Palette.row, Palette.background] {
                XCTAssertGreaterThanOrEqual(color.light.contrast(with: surface.light), 4.5, "\(level), light")
                XCTAssertGreaterThanOrEqual(color.dark.contrast(with: surface.dark), 4.5, "\(level), dark")
            }
        }
        XCTAssertGreaterThanOrEqual(Palette.brand.light.contrast(with: Palette.background.light), 4.5)
        XCTAssertGreaterThanOrEqual(Palette.brand.dark.contrast(with: Palette.row.dark), 4.5)
    }

    func testCategoryColorsCanBeReadWhateverTheyAre() {
        for hex in Palette.categoryChoices + ["#FFFFFF", "#000000", "#FFFF00", "not a color"] {
            let tile = Palette.tile(hex: hex), heading = Palette.heading(hex: hex)
            XCTAssertGreaterThanOrEqual(tile.symbol.light.contrast(with: tile.fill.light), 4.5, hex)
            XCTAssertGreaterThanOrEqual(tile.symbol.dark.contrast(with: tile.fill.dark), 4.5, hex)
            XCTAssertGreaterThanOrEqual(heading.light.contrast(with: Palette.background.light), 4.5, hex)
            XCTAssertGreaterThanOrEqual(heading.dark.contrast(with: Palette.background.dark), 4.5, hex)
        }
        XCTAssertEqual(RGB.white.contrast(with: .black), 21, accuracy: 0.01)
    }

    func testTheAccentColorIsTheBrandTeal() {
        for (style, expected) in [(UIUserInterfaceStyle.light, Palette.brand.light), (.dark, Palette.brand.dark)] {
            var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0
            UIColor(named: "AccentColor")?.resolvedColor(with: UITraitCollection(userInterfaceStyle: style))
                .getRed(&red, green: &green, blue: &blue, alpha: nil)
            XCTAssertEqual(red, expected.red, accuracy: 0.005)
            XCTAssertEqual(green, expected.green, accuracy: 0.005)
            XCTAssertEqual(blue, expected.blue, accuracy: 0.005)
        }
    }

    // MARK: - Home list

    private func entry(
        _ name: String, category: String = "", order: Int = 0, daysAgo: Double? = nil, every: Int? = nil
    ) -> HomeList.Entry {
        HomeList.Entry(
            id: UUID(), name: name, categoryName: category, sortOrder: order,
            lastCompletedAt: daysAgo.map { date(20).addingTimeInterval(-$0 * 86_400) }, intervalDays: every
        )
    }

    private func names(
        _ entries: [HomeList.Entry], query: String = "", filter: HomeFilter = .all, sort: HomeSort = .name
    ) -> [String] {
        HomeList.arranged(entries, query: query, filter: filter, sort: sort, now: date(20)).map(\.name)
    }

    func testSortingAndFiltering() {
        let entries = [
            entry("Haircut", category: "Personal Care", order: 2, daysAgo: 3, every: 42),
            entry("Oil Change", category: "Car Care", order: 0, daysAgo: 100, every: 90),
            entry("Call Parents", category: "Social & Family", order: 1, daysAgo: 13, every: 14),
            entry("Eye Exam", category: "Health", order: 3, every: 365),
            entry("Board Games", category: "Social & Family", order: 4, daysAgo: 1),
        ]
        XCTAssertEqual(names(entries, sort: .mostOverdue), ["Eye Exam", "Oil Change", "Call Parents", "Haircut", "Board Games"])
        XCTAssertEqual(names(entries, sort: .name), ["Board Games", "Call Parents", "Eye Exam", "Haircut", "Oil Change"])
        XCTAssertEqual(names(entries, sort: .recentlyLogged), ["Board Games", "Haircut", "Call Parents", "Oil Change", "Eye Exam"])
        XCTAssertEqual(names(entries, sort: .manual), ["Oil Change", "Call Parents", "Haircut", "Eye Exam", "Board Games"])
        XCTAssertEqual(names(entries, filter: .overdue), ["Eye Exam", "Oil Change"])
        XCTAssertEqual(names(entries, filter: .dueSoon), ["Call Parents"])
        XCTAssertEqual(names(entries, query: "  oil "), ["Oil Change"])
        XCTAssertEqual(names(entries, query: "social"), ["Board Games", "Call Parents"])
        XCTAssertEqual(names(entries, query: "oil", filter: .dueSoon), [])
    }

    func testTheSummary() {
        let late = entry("Oil Change", daysAgo: 100, every: 90), soon = entry("Haircut", daysAgo: 40, every: 42)
        XCTAssertEqual(HomeList.summary(of: [late, soon], now: date(20)), "1 tracker is due")
        XCTAssertEqual(HomeList.summary(of: [soon, entry("Later", daysAgo: 1, every: 42)], now: date(20)), "Next up: Haircut. Due in 2 days.")
        XCTAssertNil(HomeList.summary(of: [entry("Board Games", daysAgo: 1)], now: date(20)))
    }

    func testMovingMatchesSwiftUI() {
        for source in 0..<5 {
            for destination in 0...5 {
                var expected = Array(0..<5)
                expected.move(fromOffsets: IndexSet(integer: source), toOffset: destination)
                XCTAssertEqual(HomeList.moved(Array(0..<5), from: IndexSet(integer: source), to: destination), expected)
            }
        }
    }

    // MARK: - Stats

    private struct Vectors: Decodable {
        struct Case: Decodable {
            let name: String, interval: Int?, logs: [Double], now: Double, total: Int, streak: Int, average: Int?
        }
        struct Generated: Decodable {
            let interval: Int, total: Int, average: Int, streakAt1000: Int, streakAt1004: Int
        }
        let cases: [Case]
        let generated: Generated
    }

    private func stats(_ logs: [Double], every: Int?, now: Double) -> TrackerStats {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        return TrackerStats(
            dates: logs.map { start.addingTimeInterval($0 * 86_400) }, intervalDays: every,
            now: start.addingTimeInterval(now * 86_400)
        )
    }

    func testStatsMatchTheSharedVectors() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "stats-vectors", withExtension: "json"))
        let vectors = try JSONDecoder().decode(Vectors.self, from: Data(contentsOf: url))
        XCTAssertGreaterThan(vectors.cases.count, 5)
        for example in vectors.cases {
            let stats = stats(example.logs, every: example.interval, now: example.now)
            XCTAssertEqual(stats.total, example.total, example.name)
            XCTAssertEqual(stats.streak, example.streak, example.name)
            XCTAssertEqual(stats.averageDays, example.average, example.name)
        }

        let recent: [Double] = (0..<150).map { 1000 - 2 * Double($0) }
        let older: [Double] = (0..<10).map { 600 - 2 * Double($0) }
        let logs = recent + older
        let generated = vectors.generated
        let current = stats(logs, every: generated.interval, now: 1000)
        XCTAssertEqual(current.total, generated.total)
        XCTAssertEqual(current.averageDays, generated.average)
        XCTAssertEqual(current.streak, generated.streakAt1000)
        XCTAssertEqual(stats(logs, every: generated.interval, now: 1004).streak, generated.streakAt1004)
    }

    func testGapsAreOldestFirst() {
        XCTAssertEqual(stats([30, 20, 5], every: nil, now: 31).gaps.map { $0.days.rounded() }, [15, 10])
    }

    func testMilestones() {
        XCTAssertEqual((1...120).filter { Milestone.reached(by: $0) != nil }, [3, 7, 14, 30, 100])
    }

    @MainActor
    func testTheChartShowsTheLastTwelve() {
        let gaps = stats((0..<40).map { Double($0) }, every: 1, now: 40).gaps
        let chart = IntervalChart(gaps: gaps, targetDays: 1)
        XCTAssertEqual(chart.gaps.map(\.endedAt), gaps.suffix(12).map(\.endedAt))
    }

    func testTheChartDescribesItself() {
        let gaps = stats([30, 20, 5], every: 12, now: 31).gaps
        let chart = IntervalChartDescriptor(gaps: gaps, targetDays: 12).makeChartDescriptor()
        XCTAssertEqual(chart.summary, "From 10 to 15 days between logs. Your reminder is set to 12 days.")
        XCTAssertEqual(chart.series.first?.dataPoints.count, 2)
    }

    // MARK: - Error reports

    func testReleasesAreNamedForSentry() {
        let release = CrashReportingService.Release(info: [
            "CFBundleIdentifier": "com.example.app", "CFBundleShortVersionString": "1.2", "CFBundleVersion": "34",
        ])
        XCTAssertEqual(release.name, "com.example.app@1.2+34")
        XCTAssertEqual(release.build, "34")
    }

    /// Sync's request URLs name the account, so requests are not reported at all.
    func testSentryRecordsNoRequests() {
        let options = Options()
        CrashReportingService.keepPrivate(options)
        XCTAssertFalse(options.enableNetworkTracking)
        XCTAssertFalse(options.enableCaptureFailedRequests)
        XCTAssertFalse(options.enableNetworkBreadcrumbs)
        XCTAssertFalse(options.sendDefaultPii)
        XCTAssertFalse(options.attachScreenshot)
    }
}
