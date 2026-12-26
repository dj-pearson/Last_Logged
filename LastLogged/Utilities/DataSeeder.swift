import Foundation
import SwiftData

enum DataSeeder {

    static func seedDefaultCategoriesIfNeeded(modelContext: ModelContext) throws {
        guard try modelContext.fetchCount(TrackerStore.liveCategories()) == 0 else { return }
        insertDefaultCategories(in: modelContext)
        try modelContext.save()
    }

    /// Each install makes its own ids. The first sync folds these into the
    /// account's copies by name; see `CategoryMerge`. The ids carry the seed,
    /// which is how templates find their category after a rename.
    static func insertDefaultCategories(in context: ModelContext, now: Date = Date()) {
        for (index, category) in CategorySeed.allCases.enumerated() {
            context.insert(TrackerCategory(
                id: category.makeId(),
                name: category.seedName,
                iconName: category.iconName,
                colorHex: category.colorHex,
                sortOrder: index,
                isDefault: true,
                updatedAt: now
            ))
        }
    }
}

/// The categories every install seeds. Templates hang off the seed, not the
/// name, so a category keeps its templates when the user renames it.
enum CategorySeed: String, CaseIterable, Sendable {
    case home, health, car, personal, social, pets

    /// Seeded categories keep their English names: they are synced, and the first
    /// sync folds two devices' copies together by name (`CategoryMerge`).
    var seedName: String {
        switch self {
        case .home: "Home Maintenance"
        case .health: "Health & Wellness"
        case .car: "Car Care"
        case .personal: "Personal Care"
        case .social: "Social & Family"
        case .pets: "Pet Care"
        }
    }

    var iconName: String {
        switch self {
        case .home: "house.fill"
        case .health: "heart.fill"
        case .car: "car.fill"
        case .personal: "person.fill"
        case .social: "person.2.fill"
        case .pets: "pawprint.fill"
        }
    }

    var colorHex: String {
        switch self {
        case .home: "#4A90D9"
        case .health: "#E74C3C"
        case .car: "#F39C12"
        case .personal: "#9B59B6"
        case .social: "#2ECC71"
        case .pets: "#1ABC9C"
        }
    }

    // MARK: - Seed ids

    /// Never change or reuse one: they are written into ids that are already synced.
    private var code: UInt8 {
        switch self {
        case .home: 1
        case .health: 2
        case .car: 3
        case .personal: 4
        case .social: 5
        case .pets: 6
        }
    }

    /// Bytes 10 to 14 of a seeded id. A random id matches by chance once in 2^40.
    private static let marker: [UInt8] = [0x1A, 0x57, 0x10, 0x66, 0xED]

    /// A new random id that also records which seed it came from.
    ///
    /// The id is the one field of a category that never changes and travels with
    /// it to the account and to other devices, so the seed is kept there. Nothing
    /// new is stored or synced. The rest of the id stays random, because ids are
    /// unique across every account on the server.
    func makeId() -> UUID {
        var bytes = withUnsafeBytes(of: UUID().uuid) { Array($0) }
        bytes.replaceSubrange(10..<15, with: Self.marker)
        bytes[15] = code
        return bytes.withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
    }

    /// The seed recorded in an id made by `makeId()`.
    init?(id: UUID) {
        let bytes = withUnsafeBytes(of: id.uuid) { Array($0) }
        guard Array(bytes[10..<15]) == Self.marker,
              let seed = Self.allCases.first(where: { $0.code == bytes[15] }) else { return nil }
        self = seed
    }

    // MARK: - Recognising a category

    /// Which seed a category came from, if any.
    ///
    /// Categories seeded before seed ids existed, by the Android app or by an
    /// import have plain ids. Those are recognised by their seeded name, or, once
    /// renamed, by still being a default category with its seeded icon.
    static func of(id: UUID, name: String, iconName: String, isDefault: Bool) -> CategorySeed? {
        if let seed = CategorySeed(id: id) { return seed }
        if let seed = named(name) { return seed }
        guard isDefault else { return nil }
        return allCases.first { $0.iconName == iconName }
    }

    static func of(_ category: TrackerCategory) -> CategorySeed? {
        of(id: category.id, name: category.name, iconName: category.iconName, isDefault: category.isDefault)
    }

    /// Matched the way `CategoryMerge` matches names.
    static func named(_ name: String) -> CategorySeed? {
        let key = CategoryMerge.key(for: name)
        return allCases.first { CategoryMerge.key(for: $0.seedName) == key }
    }
}
