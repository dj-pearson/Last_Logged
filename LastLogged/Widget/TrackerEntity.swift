import AppIntents
import Foundation
import SwiftData

/// A tracker as Shortcuts, Siri and the widget's settings see it.
struct TrackerEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Tracker"
    static let defaultQuery = TrackerEntityQuery()

    let id: UUID
    let name: String
    let iconName: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", image: .init(systemName: SymbolName.drawable(iconName)))
    }
}

struct TrackerEntityQuery: EntityStringQuery {
    func entities(for identifiers: [UUID]) async throws -> [TrackerEntity] {
        try EntityStore.trackers().filter { identifiers.contains($0.id) }
    }

    func entities(matching string: String) async throws -> [TrackerEntity] {
        EntityStore.matching(string, in: try EntityStore.trackers())
    }

    func suggestedEntities() async throws -> [TrackerEntity] {
        try EntityStore.trackers()
    }
}

struct CategoryEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Category"
    static let defaultQuery = CategoryEntityQuery()

    let id: UUID
    let name: String
    let iconName: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", image: .init(systemName: SymbolName.drawable(iconName)))
    }
}

struct CategoryEntityQuery: EntityQuery {
    func entities(for identifiers: [UUID]) async throws -> [CategoryEntity] {
        try EntityStore.categories().filter { identifiers.contains($0.id) }
    }

    func suggestedEntities() async throws -> [CategoryEntity] {
        try EntityStore.categories()
    }
}

enum EntityStore {
    static func trackers() throws -> [TrackerEntity] {
        guard let container = WidgetDataProvider.shared.makeSharedModelContainer() else { return [] }
        return try trackers(in: ModelContext(container))
    }

    static func categories() throws -> [CategoryEntity] {
        guard let container = WidgetDataProvider.shared.makeSharedModelContainer() else { return [] }
        return try ModelContext(container).fetch(TrackerStore.liveCategories())
            .map { CategoryEntity(id: $0.id, name: $0.name, iconName: $0.iconName) }
    }

    static func trackers(in context: ModelContext) throws -> [TrackerEntity] {
        try context.fetch(TrackerStore.activeTrackers())
            .map { TrackerEntity(id: $0.id, name: $0.name, iconName: $0.iconName) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Exact names first, so "Walk" finds Walk before Dog Walk.
    static func matching(_ text: String, in trackers: [TrackerEntity]) -> [TrackerEntity] {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let found = trackers.filter { $0.name.localizedStandardContains(text) }
        let isExact = { (tracker: TrackerEntity) in tracker.name.localizedCaseInsensitiveCompare(text) == .orderedSame }
        return found.filter(isExact) + found.filter { !isExact($0) }
    }
}
