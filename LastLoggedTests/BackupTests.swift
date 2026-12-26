import SwiftData
import XCTest
@testable import LastLogged

@MainActor
final class BackupTests: XCTestCase {
    private var phone: Phone!

    override func setUp() async throws { phone = try Phone(FakeDatabase()) }
    override func tearDown() async throws { phone = nil }

    private func fill(_ phone: Phone) throws {
        let item = try phone.addTracker("Oil Change", interval: 90)
        _ = try phone.addTracker("Haircut")
        for days in [100.0, 10] {
            TrackerStore.logCompletion(
                for: item, at: Date().addingTimeInterval(-days * 86_400), notes: days == 10 ? "a \"note\", =1+1" : nil,
                in: phone.context
            )
        }
        try phone.context.save()
    }

    private func names(_ phone: Phone) throws -> [String] { try phone.trackers().map(\.name).sorted() }

    func testTheFileHasAndroidsShape() throws {
        try fill(phone)
        let data = try Backup.document(in: phone.context, now: Date(timeIntervalSince1970: 1_767_225_600)).json()
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(root["schemaVersion"] as? Int, 1)
        XCTAssertEqual(root["platform"] as? String, "ios")
        XCTAssertEqual(root["exportedAt"] as? String, "2026-01-01T00:00:00.000Z")
        let trackers = try XCTUnwrap(root["trackerItems"] as? [[String: Any]])
        let oil = try XCTUnwrap(trackers.first { $0["name"] as? String == "Oil Change" })
        XCTAssertEqual(Set(oil.keys), [
            "id", "name", "categoryId", "iconName", "sortOrder", "isArchived", "createdAt", "updatedAt",
            "reminderIntervalDays", "lastCompletedAt",
        ])
        let haircut = try XCTUnwrap(trackers.first { $0["name"] as? String == "Haircut" })
        XCTAssertTrue(haircut["reminderIntervalDays"] is NSNull)
        XCTAssertNil(haircut["lastCompletedAt"])
        let categories = try XCTUnwrap(root["categories"] as? [[String: Any]])
        XCTAssertEqual(Set(categories[0].keys), ["id", "name", "iconName", "colorHex", "sortOrder", "isDefault"])
        XCTAssertTrue(categories.contains { $0["id"] as? String == oil["categoryId"] as? String })
        let logs = try XCTUnwrap(root["completionLogs"] as? [[String: Any]])
        XCTAssertEqual(logs.count, 2)
        XCTAssertEqual(Set(logs[0].keys), ["id", "trackerItemId", "completedAt", "notes"])
        XCTAssertEqual(logs[0]["trackerItemId"] as? String, oil["id"] as? String)
    }

    func testAFreshPhoneGetsEverythingBackOnce() throws {
        try fill(phone)
        let document = try ExportDocument.read(try Backup.document(in: phone.context).json())
        let fresh = try Phone(FakeDatabase())
        let report = try Backup.merge(document, isPremium: false, into: fresh.context)
        try fresh.context.save()
        XCTAssertEqual(report, Backup.Report(trackers: 2, logs: 2))
        XCTAssertEqual(try names(fresh), ["Haircut", "Oil Change"])
        // The starter categories are the same ones, by name.
        XCTAssertEqual(try fresh.categories().count, 6)
        let oil = try XCTUnwrap(fresh.trackers().first { $0.name == "Oil Change" })
        XCTAssertEqual(oil.lastCompletedAt, try fresh.logs().first?.completedAt)
        XCTAssertEqual(oil.reminderIntervalDays, 90)
        XCTAssertEqual(try fresh.logs().first?.notes, "a \"note\", =1+1")

        XCTAssertEqual(try Backup.merge(document, isPremium: false, into: fresh.context), Backup.Report())
        XCTAssertEqual(try fresh.logs().count, 2)
    }

    func testImportingIntoAnAccountGivesNewIdsAndStaysIdempotent() async throws {
        try fill(phone)
        let document = try Backup.document(in: phone.context)
        let database = FakeDatabase()
        let other = try Phone(database)
        await other.signIn(Account())
        XCTAssertEqual(try Backup.merge(document, isPremium: false, into: other.context).trackers, 2)
        try other.context.save()
        XCTAssertTrue(Set(try other.trackers().map(\.id)).isDisjoint(with: document.trackerItems.map(\.id)))
        await other.service.sync()
        XCTAssertEqual(database.liveRows(.trackers).count, 2)
        XCTAssertEqual(database.liveRows(.logs).count, 2)
        XCTAssertEqual(try Backup.merge(document, isPremium: false, into: other.context), Backup.Report())
    }

    func testADeletedTrackerComesBackAndANewerEditStays() throws {
        try fill(phone)
        let document = try Backup.document(in: phone.context)
        let haircut = try XCTUnwrap(phone.trackers().first { $0.name == "Haircut" })
        let oil = try XCTUnwrap(phone.trackers().first { $0.name == "Oil Change" })
        try TrackerStore.deleteTracker(oil, in: phone.context)
        haircut.name = "Trim"
        haircut.markEdited()
        try phone.context.save()

        XCTAssertEqual(try Backup.merge(document, isPremium: false, into: phone.context), Backup.Report(trackers: 1, logs: 2))
        XCTAssertEqual(try names(phone), ["Oil Change", "Trim"])
    }

    func testTheFreePlanKeepsItsLimit() throws {
        for index in 0..<4 { _ = try phone.addTracker("Mine \(index)") }
        let other = try Phone(FakeDatabase())
        for index in 0..<3 { _ = try other.addTracker("Theirs \(index)") }
        let report = try Backup.merge(try Backup.document(in: other.context), isPremium: false, into: phone.context)
        XCTAssertEqual(report, Backup.Report(trackers: 3, logs: 0, archivedForRoom: 2))
        XCTAssertEqual(try phone.context.fetchCount(TrackerStore.activeTrackers()), 5)
        XCTAssertEqual(
            SettingsViewModel.text(for: report),
            "Trackers added: 3. History entries added: 0. The free plan had no room for 2 trackers, so they're in the archive."
        )
    }

    func testFilesThatAreNotOursChangeNothing() throws {
        let settings = SettingsViewModel(modelContext: phone.context)
        for text in ["", "{}", "[]", "not json", #"{"schemaVersion":1,"categories":[],"trackerItems":[{"id":"x"}],"completionLogs":[]}"#] {
            XCTAssertThrowsError(try settings.importData(Data(text.utf8)), text) {
                XCTAssertEqual($0 as? ExportDocument.ReadingProblem, .notAnExport)
            }
        }
        XCTAssertThrowsError(try settings.importData(Data(#"{"schemaVersion":2,"stuff":{}}"#.utf8))) {
            XCTAssertEqual($0 as? ExportDocument.ReadingProblem, .madeByNewerVersion)
        }
        XCTAssertTrue(try phone.trackers().isEmpty)
    }

    /// Written by hand, as Android and the server write it, with sections iOS ignores.
    func testAFileFromTheServerOrAndroid() throws {
        let text = """
        {"schemaVersion":1,"exportedAt":"2026-05-01T08:00:00.000Z","platform":"server","profile":{"id":"1"},
         "categories":[{"id":"6f1c1f4e-0000-4000-8000-000000000001","name":"garden","iconName":"leaf.fill","colorHex":"oops","sortOrder":0,"isDefault":false}],
         "trackerItems":[{"id":"6f1c1f4e-0000-4000-8000-000000000002","name":"Prune roses","categoryId":"6f1c1f4e-0000-4000-8000-000000000001",
           "iconName":"leaf.fill","sortOrder":0,"isArchived":false,"createdAt":"2025-01-01T00:00:00.000Z","updatedAt":"2025-01-01T00:00:00.000Z",
           "reminderIntervalDays":99999,"lastCompletedAt":"2020-01-01T00:00:00.000Z"}],
         "completionLogs":[{"id":"6f1c1f4e-0000-4000-8000-000000000003","trackerItemId":"6f1c1f4e-0000-4000-8000-000000000002",
           "completedAt":"2026-04-01T10:00:00.000Z","notes":null},
           {"id":"6f1c1f4e-0000-4000-8000-000000000004","trackerItemId":"6f1c1f4e-0000-4000-8000-00000000ffff","completedAt":"2026-04-01T10:00:00.000Z"}],
         "devices":[]}
        """
        let settings = SettingsViewModel(modelContext: phone.context)
        try settings.importData(Data(text.utf8))
        let item = try XCTUnwrap(phone.trackers().first)
        XCTAssertEqual(item.reminderIntervalDays, 3650)
        XCTAssertEqual(item.lastCompletedAt, SyncDate.date(from: "2026-04-01T10:00:00.000Z"))
        XCTAssertEqual(try phone.categories().last?.colorHex, Palette.defaultCategory)
        XCTAssertEqual(try phone.logs().count, 1)
        XCTAssertEqual(settings.noticeMessage, "Trackers added: 1. History entries added: 1.")
    }

    /// The server takes only `#RRGGBB`, and refuses the category's trackers along with it.
    func testColorsAreStoredTheWayTheServerTakesThem() throws {
        let given = ["1a8A7a", " #0F5F55 ", "#0F5F55", "#fff", "+12345", ""]
        let document = ExportDocument(
            schemaVersion: 1, exportedAt: nil, platform: nil,
            categories: given.enumerated().map { index, color in
                .init(id: UUID(), name: "Color \(index)", iconName: "star", colorHex: color, sortOrder: index, isDefault: false)
            },
            trackerItems: [], completionLogs: []
        )
        _ = try Backup.merge(document, isPremium: false, into: phone.context)
        XCTAssertEqual(
            try phone.categories().suffix(given.count).map(\.colorHex),
            ["#1a8A7a", "#0F5F55", "#0F5F55"] + Array(repeating: Palette.defaultCategory, count: 3)
        )
    }

    /// A file from someone else's account, imported before anyone signed in here.
    /// Its ids belong to that account on the server, which refuses them to anyone else.
    func testAnotherAccountsFileImportedSignedOutIsAllSentAfterSigningIn() async throws {
        let database = FakeDatabase()
        let a = Account(), b = Account()
        let first = try Phone(database)
        await first.signIn(a)
        let garage = TrackerCategory(name: "Garage", iconName: "car", colorHex: "#0F5F55")
        first.context.insert(garage)
        let oil = TrackerItem(name: "Oil Change", categoryId: garage.id)
        first.context.insert(oil)
        let log = TrackerStore.logCompletion(for: oil, in: first.context)
        try first.context.save()
        await first.service.sync()
        XCTAssertEqual(first.service.unsentCount, 0)
        let file = try ExportDocument.read(try Backup.document(in: first.context).json())

        let second = try Phone(database)
        _ = try Backup.merge(file, isPremium: true, into: second.context)
        try second.context.save()
        await second.signIn(b)

        XCTAssertNil(second.service.lastFailure)
        XCTAssertEqual(second.service.unsentCount, 0)
        XCTAssertEqual(second.service.refusedCount, 0)
        func owner(_ row: FakeDatabase.Row?) -> UUID? { (row?["user_id"] as? String).flatMap(UUID.init) }
        func names(_ table: SyncTable, of account: Account) -> [String] {
            database.liveRows(table).filter { owner($0) == account.profileId }.compactMap { $0["name"] as? String }
        }
        XCTAssertEqual(names(.trackers, of: b), ["Oil Change"])
        XCTAssertTrue(names(.categories, of: b).contains("Garage"))
        XCTAssertEqual(database.liveRows(.logs).filter { owner($0) == b.profileId }.count, 1)
        for (table, id) in [(SyncTable.categories, garage.id), (.trackers, oil.id), (.logs, log.id)] {
            XCTAssertEqual(owner(database.row(table, id)), a.profileId, "A's rows stay A's")
        }

        // The ids an import into B's account picks, so importing the file again adds nothing.
        let copy = try XCTUnwrap(second.trackers().first)
        XCTAssertEqual(copy.id, ExportDocument.importedId(oil.id, owner: b.user.id))
        XCTAssertEqual(try second.categories().first { $0.name == "Garage" }?.id, copy.categoryId)
        XCTAssertEqual(try second.logs().map(\.trackerItemId), [copy.id])
        XCTAssertEqual(try Backup.merge(file, isPremium: true, into: second.context), Backup.Report())
    }

    // MARK: - docs/data-file.md

    private func sample() throws -> Data {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "data-file-sample", withExtension: "json"))
        return try Data(contentsOf: url)
    }

    func testTheSampleFileIsWhatThisAppWrites() throws {
        let written = try JSONSerialization.jsonObject(with: ExportDocument.read(try sample()).json())
        XCTAssertEqual(written as? NSDictionary, try JSONSerialization.jsonObject(with: try sample()) as? NSDictionary)
    }

    func testTheSampleFileImportsAndExportsUnchanged() throws {
        try SettingsViewModel(modelContext: phone.context).importData(try sample())
        let before = try ExportDocument.read(try sample())
        let after = try Backup.document(in: phone.context)
        XCTAssertEqual(try phone.categories().count, 7, "Home Maintenance was here already")
        XCTAssertEqual(after.completionLogs, before.completionLogs)
        XCTAssertEqual(Set(after.trackerItems.map(\.id)), Set(before.trackerItems.map(\.id)))
        for old in before.trackerItems {
            let new = try XCTUnwrap(after.trackerItems.first { $0.id == old.id })
            XCTAssertEqual(new.name, old.name)
            XCTAssertEqual(new.iconName, old.iconName)
            XCTAssertEqual(new.isArchived, old.isArchived)
            XCTAssertEqual(new.createdAt, old.createdAt)
            XCTAssertEqual(new.reminderIntervalDays, old.reminderIntervalDays)
            XCTAssertEqual(new.lastCompletedAt, old.lastCompletedAt)
        }
    }

    /// Android has to come to the same id, or a file imported on both phones doubles up.
    func testTheDocumentedIdForAnAccount() throws {
        let id = ExportDocument.importedId(
            try XCTUnwrap(UUID(uuidString: "0b6f0f5a-1c1e-4b52-9a43-2f1d5a7c0101")),
            owner: try XCTUnwrap(UUID(uuidString: "11111111-2222-4333-8444-555555555555"))
        )
        XCTAssertEqual(id.uuidString.lowercased(), "7c5f8634-f5be-8014-b68c-a8399dbb477b")
    }

    func testTheSpreadsheetFile() throws {
        try fill(phone)
        let csv = try Backup.document(in: phone.context).historyCSV()
        let lines = csv.components(separatedBy: "\r\n")
        XCTAssertEqual(lines[0], "\u{FEFF}tracker,category,completedAt,notes")
        XCTAssertEqual(lines.count, 4)
        XCTAssertTrue(lines[1].hasPrefix("Oil Change,Home Maintenance,"))
        XCTAssertTrue(lines[1].hasSuffix(#","a ""note"", =1+1""#))
        XCTAssertEqual(ExportDocument.csvCell("=SUM(A1)"), "'=SUM(A1)")
        XCTAssertEqual(ExportDocument.csvCell("two\nlines"), "\"two\nlines\"")
        XCTAssertEqual(ExportDocument.csvCell("plain"), "plain")
    }

    func testExportingMakesAFileAndSigningOutRemovesIt() throws {
        try fill(phone)
        let settings = SettingsViewModel(modelContext: phone.context)
        XCTAssertNil(settings.exportedFile)
        settings.exportDataLocally(as: .json)
        let url = try XCTUnwrap(settings.exportedFile?.url)
        XCTAssertTrue(url.lastPathComponent.hasPrefix("lastlogged-export-"))
        XCTAssertEqual(url.pathExtension, "json")
        settings.importFile(.success(url))
        XCTAssertEqual(settings.noticeMessage, "Everything in this file was here already.")
        settings.exportDataLocally(as: .csv)
        XCTAssertEqual(settings.exportedFile?.url.pathExtension, "csv")
        Backup.removeFiles()
        XCTAssertFalse(FileManager.default.fileExists(atPath: Backup.directory.path()))
        settings.importFile(.success(url))
        XCTAssertNotNil(settings.lastError)
    }
}
