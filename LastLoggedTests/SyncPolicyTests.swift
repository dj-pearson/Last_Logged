import XCTest
@testable import LastLogged

final class SyncPolicyTests: XCTestCase {
    private func json<R: SyncRow>(_ row: R) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(row)) as? [String: Any])
    }

    private func tracker(interval: Int?, completed: Date?) -> TrackerRow {
        TrackerRow(
            id: UUID(), userId: UUID(), name: "Oil", categoryId: UUID(), reminderIntervalDays: interval,
            lastCompletedAt: completed, createdAt: Date(), sortOrder: 0, iconName: "car", isArchived: false,
            clientUpdatedAt: Date(timeIntervalSince1970: 1.5), updatedAt: ServerTimestamp(date: Date()), deletedAt: nil
        )
    }

    // MARK: - Encoding

    func testClearedFieldsAreSentAsExplicitNulls() throws {
        let row = try json(tracker(interval: nil, completed: nil))
        XCTAssertTrue(row["reminder_interval_days"] is NSNull)
        XCTAssertTrue(row["last_completed_at"] is NSNull)
        XCTAssertTrue(row["deleted_at"] is NSNull)

        let log = LogRow(
            id: UUID(), userId: UUID(), trackerItemId: UUID(), completedAt: Date(), notes: nil,
            clientUpdatedAt: Date(), updatedAt: nil, deletedAt: nil
        )
        XCTAssertTrue(try json(log)["notes"] is NSNull)
    }

    func testValuesAreSentWhenPresent() throws {
        let row = try json(tracker(interval: 90, completed: Date(timeIntervalSince1970: 1000.25)))
        XCTAssertEqual(row["reminder_interval_days"] as? Int, 90)
        XCTAssertEqual(row["last_completed_at"] as? String, "1970-01-01T00:16:40.250Z")
        XCTAssertEqual(row["client_updated_at"] as? String, "1970-01-01T00:00:01.500Z")
    }

    func testTheServersOwnColumnIsNeverSent() throws {
        XCTAssertNil(try json(tracker(interval: 1, completed: nil))["updated_at"])
    }

    // MARK: - Dates

    func testParsesWhatPostgresReturns() throws {
        for text in ["1970-01-01T00:16:40.25+00:00", "1970-01-01T00:16:40.250000Z", "1970-01-01T01:16:40.25+01:00"] {
            let date = try XCTUnwrap(SyncDate.date(from: text), text)
            XCTAssertEqual(date.timeIntervalSince1970, 1000.25, accuracy: 0.0001, text)
        }
        XCTAssertNil(SyncDate.date(from: "yesterday"))
    }

    func testDatesSurviveARoundTrip() {
        for offset in [0, 0.001, 0.999, 1_766_400_000.123] {
            let date = SyncDate.truncated(Date(timeIntervalSince1970: offset))
            XCTAssertEqual(SyncDate.date(from: SyncDate.string(from: date)).map(SyncDate.truncated), date)
        }
    }

    func testAnEditIsNewerThanTheLastOneEvenIfTheClockWentBack() {
        let previous = Date(timeIntervalSince1970: 5000)
        XCTAssertGreaterThan(EditClock.next(after: previous, now: Date(timeIntervalSince1970: 100)), previous)
    }

    func testPagingKeepsTheServersPrecision() throws {
        let id = UUID()
        let stamp = try XCTUnwrap(ServerTimestamp("2026-01-02T03:04:05.123456+00:00"))
        XCTAssertEqual(
            PullPosition.after(stamp, id: id).orFilter,
            "updated_at.gt.\"2026-01-02T03:04:05.123456Z\",and(updated_at.eq.\"2026-01-02T03:04:05.123456Z\",id.gt.\(id.uuidString.lowercased()))"
        )
    }

    // MARK: - Decisions

    func testCursorOverlapsAndNeverGoesBack() {
        let cursor = Date(timeIntervalSince1970: 1000)
        XCTAssertEqual(SyncPolicy.pullStart(cursor: nil), .beginning)
        XCTAssertEqual(SyncPolicy.pullStart(cursor: cursor), .since(Date(timeIntervalSince1970: 700)))
        XCTAssertEqual(SyncPolicy.advancedCursor(cursor, seen: Date(timeIntervalSince1970: 900)), cursor)
        XCTAssertEqual(SyncPolicy.advancedCursor(cursor, seen: nil), cursor)
    }

    func testOnlyALongAbsenceNeedsEverythingAgain() {
        let now = Date(timeIntervalSince1970: 1_000_000_000)
        func away(days: Double) -> Bool {
            SyncPolicy.needsFullResync(lastSyncedAt: now.addingTimeInterval(-days * 86_400), now: now)
        }
        XCTAssertFalse(away(days: 0))
        XCTAssertFalse(away(days: 89.9))
        XCTAssertTrue(away(days: 90))
        XCTAssertFalse(SyncPolicy.needsFullResync(lastSyncedAt: nil, now: now), "the first sync has its own rules")
    }

    func testOnlyAnUnsentNewerEditBeatsTheServer() {
        let old = Date(timeIntervalSince1970: 1), new = Date(timeIntervalSince1970: 2)
        XCTAssertTrue(SyncPolicy.keepsLocalRow(hasUnsentEdit: true, localEdit: new, remoteEdit: old))
        XCTAssertFalse(SyncPolicy.keepsLocalRow(hasUnsentEdit: true, localEdit: old, remoteEdit: new))
        XCTAssertFalse(SyncPolicy.keepsLocalRow(hasUnsentEdit: false, localEdit: new, remoteEdit: old))
    }

    func testIntervalsStayInTheServersRange() {
        XCTAssertNil(SyncPolicy.validInterval(0))
        XCTAssertEqual(SyncPolicy.validInterval(9999), 3650)
        XCTAssertEqual(SyncPolicy.validInterval(30), 30)
    }

    // MARK: - Failures and retries

    func testFailuresAreSortedByWhatToDoAboutThem() {
        XCTAssertEqual(SyncFailure.from(urlError: .notConnectedToInternet), .offline)
        XCTAssertTrue(SyncFailure.from(urlError: .timedOut).isRetryable)
        XCTAssertEqual(SyncFailure.from(httpStatus: 401), .unauthorized)
        XCTAssertTrue(SyncFailure.from(httpStatus: 503).isRetryable)
        XCTAssertEqual(SyncFailure.from(httpStatus: 403), .permanent("http_403"))
        XCTAssertEqual(SyncFailure.from(postgrestCode: "PGRST301"), .unauthorized)
        XCTAssertEqual(SyncFailure.from(postgrestCode: "42501"), .rowRejected("42501"))
        XCTAssertEqual(SyncFailure.from(postgrestCode: "23514"), .rowRejected("23514"))
        XCTAssertTrue(SyncFailure.from(postgrestCode: "57014").isRetryable)
    }

    func testOnlyTransientFailuresAreRetried() async {
        for (failure, expected) in [
            (SyncFailure.transient("http_503"), 3), (.rowRejected("42501"), 1), (.permanent("x"), 1),
            (.unauthorized, 1), (.offline, 1),
        ] {
            var attempts = 0
            do {
                try await instantRetry.run {
                    attempts += 1
                    throw failure
                }
                XCTFail("should throw")
            } catch {
                XCTAssertEqual(error as? SyncFailure, failure)
            }
            XCTAssertEqual(attempts, expected, "\(failure)")
        }
    }

    // MARK: - Categories

    func testDefaultCategoriesFoldIntoTheAccountsCopy() {
        let local = UUID(), remote = UUID(), custom = UUID()
        let result = CategoryMerge.replacements(for: [
            .init(id: local, name: "Car Care", isDefault: true, isRemote: false),
            .init(id: remote, name: "car care ", isDefault: true, isRemote: true),
            .init(id: custom, name: "Boats", isDefault: false, isRemote: false),
        ])
        XCTAssertEqual(result, [local: remote])
    }

    func testEveryDeviceKeepsTheSameRemoteCopy() {
        let ids = (0..<4).map { _ in UUID() }
        let candidates = ids.map { CategoryMerge.Candidate(id: $0, name: "Car", isDefault: true, isRemote: true) }
        let result = CategoryMerge.replacements(for: candidates)
        XCTAssertEqual(result, CategoryMerge.replacements(for: candidates.reversed()))
        XCTAssertEqual(Set(result.values).count, 1)
        XCTAssertEqual(result.count, 3)
    }
}
