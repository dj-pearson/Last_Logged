import XCTest
@testable import LastLogged

final class CategoryTemplatesTests: XCTestCase {

    func testEveryCategoryHasAtLeastOneTemplate() {
        XCTAssertFalse(CategoryTemplates.templates.isEmpty)

        for (category, items) in CategoryTemplates.templates {
            XCTAssertFalse(
                items.isEmpty,
                "Category '\(category)' is offered in the picker but has no templates"
            )
        }
    }

    func testTemplatesForKnownCategory() {
        let items = CategoryTemplates.templates(for: "Home Maintenance")

        XCTAssertFalse(items.isEmpty)
        XCTAssertTrue(items.contains { $0.name == "HVAC Filter" })
    }

    func testTemplatesForUnknownCategoryReturnsEmptyRatherThanCrashing() {
        XCTAssertTrue(CategoryTemplates.templates(for: "Nonexistent").isEmpty)
        XCTAssertTrue(CategoryTemplates.templates(for: "").isEmpty)
    }

    func testNamesMatchTheWayCategoriesAreMerged() {
        XCTAssertEqual(CategoryTemplates.templates(for: " home maintenance").map(\.id),
                       CategoryTemplates.templates(for: "Home Maintenance").map(\.id))
    }

    func testEverySeedHasTemplates() {
        for seed in CategorySeed.allCases {
            XCTAssertFalse(CategoryTemplates.templates(for: seed).isEmpty, seed.rawValue)
        }
    }

    func testTemplateIdsAreUnique() {
        let ids = CategoryTemplates.templates.values.flatMap { $0 }.map(\.id)
        XCTAssertEqual(ids.count, Set(ids).count)
    }

    // MARK: - Seed ids

    func testSeededIdsCarryTheirSeed() {
        for seed in CategorySeed.allCases {
            let first = seed.makeId()
            let second = seed.makeId()
            XCTAssertNotEqual(first, second, "ids are unique across accounts on the server")
            XCTAssertEqual(CategorySeed(id: first), seed)
            XCTAssertEqual(CategorySeed(id: second), seed)
        }
        XCTAssertNil(CategorySeed(id: UUID()))
    }

    func testASeededIdIsStillAVersion4UUID() {
        let id = CategorySeed.car.makeId().uuidString
        XCTAssertEqual(Array(id)[14], "4")
        XCTAssertTrue("89AB".contains(Array(id)[19]))
        XCTAssertEqual(UUID(uuidString: id)?.uuidString, id)
    }

    @MainActor
    func testRenamingASeededCategoryKeepsItsTemplates() throws {
        // The container has to outlive its context.
        let container = try LocalStore.makeInMemoryContainer()
        let context = container.mainContext
        try DataSeeder.seedDefaultCategoriesIfNeeded(modelContext: context)
        let car = try XCTUnwrap(try context.fetch(TrackerStore.liveCategories()).first { $0.name == "Car Care" })
        let before = CategoryTemplates.templates(for: car).map(\.id)
        XCTAssertFalse(before.isEmpty)

        try TrackerStore.updateCategory(car, name: "My Truck", iconName: "bolt.fill", colorHex: "#E74C3C", in: context)

        XCTAssertEqual(car.name, "My Truck")
        XCTAssertEqual(CategoryTemplates.templates(for: car).map(\.id), before)
        let groups = CategoryTemplates.groups(for: try context.fetch(TrackerStore.liveCategories()))
        XCTAssertEqual(groups.count, CategorySeed.allCases.count)
        XCTAssertTrue(groups.contains { $0.category.id == car.id })
    }

    @MainActor
    func testARenamedCategoryKeepsItsTemplatesOnTheOtherPhone() async throws {
        let database = FakeDatabase()
        let account = Account()
        let first = try Phone(database)
        await first.signIn(account)
        let second = try Phone(database)
        await second.signIn(account)

        let car = try XCTUnwrap(try first.categories().first { $0.name == "Car Care" })
        try TrackerStore.updateCategory(car, name: "My Truck", iconName: "bolt.fill", colorHex: car.colorHex, in: first.context)
        try first.context.save()
        await first.service.sync()
        await second.service.sync()

        let synced = try XCTUnwrap(try second.categories().first { $0.name == "My Truck" })
        XCTAssertEqual(CategoryTemplates.templates(for: synced).map(\.id),
                       CategoryTemplates.templates(for: .car).map(\.id))
    }

    func testCategoriesFromBeforeSeedIdsAreStillRecognised() {
        // Seeded by an older version or by Android: a plain id.
        XCTAssertEqual(CategorySeed.of(id: UUID(), name: "Car Care", iconName: "car.fill", isDefault: true), .car)
        // Renamed since, but still the default category with its seeded icon.
        XCTAssertEqual(CategorySeed.of(id: UUID(), name: "My Truck", iconName: "car.fill", isDefault: true), .car)
        // A category the user made is only matched by name.
        XCTAssertNil(CategorySeed.of(id: UUID(), name: "Boats", iconName: "car.fill", isDefault: false))
        XCTAssertNil(CategorySeed.of(id: UUID(), name: "My Truck", iconName: "bolt.fill", isDefault: true))
    }

    @MainActor
    func testEachSeedsTemplatesAreOfferedOnce() throws {
        // The container has to outlive its context.
        let container = try LocalStore.makeInMemoryContainer()
        let context = container.mainContext
        let renamed = TrackerCategory(id: CategorySeed.car.makeId(), name: "My Truck", iconName: "car.fill", colorHex: "#F39C12", isDefault: true)
        let custom = TrackerCategory(name: "car care", iconName: "car.fill", colorHex: "#F39C12")
        context.insert(renamed)
        context.insert(custom)

        let groups = CategoryTemplates.groups(for: [renamed, custom])
        XCTAssertEqual(groups.map(\.category.id), [renamed.id])
        XCTAssertTrue(CategoryTemplates.groups(for: []).isEmpty, "the picker shows its empty state")
    }

    func testAllTemplatesHaveUsableReminderIntervals() {
        for (category, items) in CategoryTemplates.templates {
            for item in items {
                XCTAssertGreaterThan(
                    item.reminderIntervalDays, 0,
                    "\(category)/\(item.name) has a non-positive reminder interval"
                )
                XCTAssertLessThanOrEqual(
                    item.reminderIntervalDays, 3650,
                    "\(category)/\(item.name) has an implausible reminder interval"
                )
            }
        }
    }

    func testAllTemplatesHaveNamesAndIcons() {
        for (category, items) in CategoryTemplates.templates {
            for item in items {
                XCTAssertFalse(item.name.isEmpty, "Empty template name in \(category)")
                XCTAssertFalse(item.iconName.isEmpty, "Empty icon for \(category)/\(item.name)")
            }
        }
    }

    func testTemplateNamesAreUniqueWithinACategory() {
        for (category, items) in CategoryTemplates.templates {
            let names = items.map(\.name)
            XCTAssertEqual(
                names.count, Set(names).count,
                "Duplicate template names in \(category)"
            )
        }
    }

    func testTemplateNamesSurviveSanitization() {
        // A template name that the sanitizer would alter would be saved
        // differently from what the picker displayed.
        for (_, items) in CategoryTemplates.templates {
            for item in items {
                XCTAssertEqual(InputSanitizer.sanitizeTrackerName(item.name), item.name)
            }
        }
    }
}
