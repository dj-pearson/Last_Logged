import XCTest
import SwiftData
@testable import LastLogged

/// The widget extension writes to the same SQLite file from another process.
/// Two containers on one URL stand in for the two processes.
@MainActor
final class SharedStoreTests: XCTestCase {
    func testRefetchSeesChangesSavedByAnotherContainer() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).sqlite")
        let schema = Schema(versionedSchema: SchemaV1.self)
        let app = try ModelContainer(for: schema, configurations: [ModelConfiguration(url: url)])
        let item = TrackerItem(name: "Oil", categoryId: UUID())
        app.mainContext.insert(item)
        try app.mainContext.save()
        XCTAssertNil(item.lastCompletedAt)

        let widget = try ModelContainer(for: schema, configurations: [ModelConfiguration(url: url)])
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
}
