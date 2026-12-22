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

    static func makeContainer(url: URL? = sharedURL) throws -> ModelContainer {
        let configuration = url.map { ModelConfiguration(url: $0) } ?? ModelConfiguration()
        return try ModelContainer(
            for: schema,
            migrationPlan: LastLoggedMigrationPlan.self,
            configurations: [configuration]
        )
    }

    /// For tests and previews.
    static func makeInMemoryContainer() throws -> ModelContainer {
        try ModelContainer(for: schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
    }
}
