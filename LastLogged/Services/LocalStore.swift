import CoreData
import Foundation
import SwiftData

/// The one database shared by the app and its widget.
enum LocalStore {
    static let appGroup = "group.com.pearsonmedia.lastlogged"

    static var schema: Schema { Schema(versionedSchema: SchemaV2.self) }

    static var sharedURL: URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: appGroup)?
            .appending(path: "LastLogged.sqlite")
    }

    /// Why the widget didn't open the database.
    enum OpenError: Error, Equatable {
        /// No database yet, or one from another version of the app. The app moves
        /// it to this version the next time it opens.
        case needsApp
    }

    /// For the app only: the one place the database is migrated.
    static func makeContainer(url: URL? = sharedURL) throws -> ModelContainer {
        let configuration = url.map { ModelConfiguration(url: $0) } ?? ModelConfiguration()
        return try ModelContainer(
            for: schema,
            migrationPlan: LastLoggedMigrationPlan.self,
            configurations: [configuration]
        )
    }

    /// For the widget and its intents. Opens the database only when it's already at
    /// this version, so a second process never migrates it while the app does.
    static func openWithoutMigrating(url: URL) throws -> ModelContainer {
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else {
            throw OpenError.needsApp
        }
        let metadata = try NSPersistentStoreCoordinator.metadataForPersistentStore(type: .sqlite, at: url)
        guard isCurrent(metadata) else { throw OpenError.needsApp }
        // No migration plan, and the version matches, so nothing here rewrites the file.
        return try ModelContainer(for: schema, configurations: [ModelConfiguration(url: url)])
    }

    static func isCurrent(_ metadata: [String: Any]) -> Bool {
        NSManagedObjectModel.makeManagedObjectModel(for: SchemaV2.models)?
            .isConfiguration(withName: nil, compatibleWithStoreMetadata: metadata) ?? false
    }

    /// For tests and previews.
    static func makeInMemoryContainer() throws -> ModelContainer {
        try ModelContainer(for: schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
    }
}
