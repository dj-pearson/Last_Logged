import CoreData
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

        let other = ModelContext(try LocalStore.makeContainer(url: url))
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
        try writeVersionOneStore([
            "TrackerCategory": [
                "id": categoryId, "name": "Car Care", "iconName": "car.fill", "colorHex": "#F39C12",
                "sortOrder": 0, "isDefault": true,
            ],
            "TrackerItem": [
                "id": trackerId, "name": "Oil", "categoryId": categoryId, "lastCompletedAt": edited,
                "createdAt": edited, "updatedAt": edited, "sortOrder": 0, "iconName": "car.fill",
                "isArchived": false,
            ],
            "CompletionLog": [
                "id": logId, "trackerItemId": trackerId, "completedAt": edited, "notes": "Full synthetic",
            ],
        ])

        let context = try LocalStore.makeContainer(url: url).mainContext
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
    }

    /// Written through Core Data. The app hosting these tests already has the
    /// current classes loaded, and SwiftData finds classes by entity name, so the
    /// old ones can't be inserted in the same process.
    private func writeVersionOneStore(_ rows: [String: [String: Any]]) throws {
        let model = try XCTUnwrap(NSManagedObjectModel.makeManagedObjectModel(for: SchemaV1.models))
        let coordinator = NSPersistentStoreCoordinator(managedObjectModel: model)
        let store = try coordinator.addPersistentStore(
            ofType: NSSQLiteStoreType, configurationName: nil, at: url,
            options: [NSPersistentHistoryTrackingKey: true]
        )
        let context = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
        context.persistentStoreCoordinator = coordinator
        for (entity, values) in rows {
            let object = NSEntityDescription.insertNewObject(forEntityName: entity, into: context)
            for (key, value) in values { object.setValue(value, forKey: key) }
            guard let status = object.entity.attributesByName["syncStatus"] else { continue }
            print("syncStatus is stored as attribute type \(status.type.rawValue)")
            if let composite = status as? NSCompositeAttributeDescription {
                object.setValue(
                    Dictionary(uniqueKeysWithValues: composite.elements.map { ($0.name, 0) }), forKey: "syncStatus"
                )
            } else {
                object.setValue(0, forKey: "syncStatus")
            }
        }
        try context.save()
        try coordinator.remove(store)
    }
}
