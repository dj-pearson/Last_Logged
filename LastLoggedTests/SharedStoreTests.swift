import SwiftData
import XCTest
@testable import LastLogged

/// The widget extension writes to the same SQLite file from another process.
/// Two containers on one URL stand in for the two processes.
@MainActor
final class SharedStoreTests: XCTestCase {
    private let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).sqlite")

    func testRefetchSeesChangesSavedByAnotherContainer() throws {
        let app = try LocalStore.makeContainer(url: url)
        let item = TrackerItem(name: "Oil", categoryId: UUID())
        app.mainContext.insert(item)
        try app.mainContext.save()
        XCTAssertNil(item.lastCompletedAt)

        let widget = try LocalStore.makeContainer(url: url)
        let other = ModelContext(widget)
        let copy = try XCTUnwrap(other.fetch(FetchDescriptor<TrackerItem>()).first)
        copy.lastCompletedAt = Date(timeIntervalSince1970: 1000)
        other.insert(CompletionLog(trackerItemId: copy.id))
        try other.save()

        XCTAssertEqual(try app.mainContext.fetch(FetchDescriptor<CompletionLog>()).count, 1)
        let again = try XCTUnwrap(app.mainContext.fetch(FetchDescriptor<TrackerItem>()).first)
        XCTAssertEqual(again.lastCompletedAt, Date(timeIntervalSince1970: 1000), "refetch")
        XCTAssertEqual(item.lastCompletedAt, Date(timeIntervalSince1970: 1000), "same object")
    }

    func testAVersionOneDatabaseOpensWithItsDataPending() throws {
        let trackerId = UUID(), logId = UUID(), categoryId = UUID()
        let edited = Date(timeIntervalSince1970: 1_700_000_000)
        do {
            let old = try ModelContainer(
                for: Schema(versionedSchema: SchemaV1.self), configurations: [ModelConfiguration(url: url)]
            )
            let context = ModelContext(old)
            context.insert(SchemaV1.TrackerCategory(id: categoryId, name: "Car Care"))
            context.insert(SchemaV1.TrackerItem(
                id: trackerId, name: "Oil", categoryId: categoryId, lastCompletedAt: edited, updatedAt: edited
            ))
            context.insert(SchemaV1.CompletionLog(
                id: logId, trackerItemId: trackerId, completedAt: edited, notes: "Full synthetic"
            ))
            try context.save()
        }

        // A context doesn't keep its container alive, and crashes without it.
        let container = try LocalStore.makeContainer(url: url)
        let context = container.mainContext
        let item = try XCTUnwrap(context.fetch(FetchDescriptor<TrackerItem>()).first)
        XCTAssertEqual(item.id, trackerId)
        XCTAssertEqual(item.name, "Oil")
        XCTAssertEqual(item.lastCompletedAt, edited)
        XCTAssertEqual(item.updatedAt, edited)
        XCTAssertEqual(item.syncStatus, .pending)
        XCTAssertNil(item.deletedAt)

        let log = try XCTUnwrap(context.fetch(FetchDescriptor<CompletionLog>()).first)
        XCTAssertEqual(log.id, logId)
        XCTAssertEqual(log.notes, "Full synthetic")
        XCTAssertEqual(log.syncStatus, .pending)
        XCTAssertEqual(log.updatedAt, Date(timeIntervalSince1970: 0))

        XCTAssertEqual(try context.fetch(FetchDescriptor<TrackerCategory>()).map(\.id), [categoryId])
        XCTAssertNil(try SyncState.existing(in: context))
        withExtendedLifetime(container) {}
    }
}
