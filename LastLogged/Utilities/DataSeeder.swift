import Foundation
import SwiftData

enum DataSeeder {

    private static let defaults: [(name: String, iconName: String, colorHex: String)] = [
        ("Home Maintenance", "house.fill", "#4A90D9"),
        ("Health & Wellness", "heart.fill", "#E74C3C"),
        ("Car Care", "car.fill", "#F39C12"),
        ("Personal Care", "person.fill", "#9B59B6"),
        ("Social & Family", "person.2.fill", "#2ECC71"),
        ("Pet Care", "pawprint.fill", "#1ABC9C"),
    ]

    static func seedDefaultCategoriesIfNeeded(modelContext: ModelContext) throws {
        guard try modelContext.fetchCount(TrackerStore.liveCategories()) == 0 else { return }
        insertDefaultCategories(in: modelContext)
        try modelContext.save()
    }

    /// Each install makes its own ids. The first sync folds these into the
    /// account's copies by name; see `CategoryMerge`.
    static func insertDefaultCategories(in context: ModelContext, now: Date = Date()) {
        for (index, category) in defaults.enumerated() {
            context.insert(TrackerCategory(
                name: category.name,
                iconName: category.iconName,
                colorHex: category.colorHex,
                sortOrder: index,
                isDefault: true,
                updatedAt: now
            ))
        }
    }
}
