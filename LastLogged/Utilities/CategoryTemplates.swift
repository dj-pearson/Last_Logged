import Foundation

struct TemplateItem: Identifiable, Hashable, Sendable {
    /// Stable across launches and languages, e.g. `car.oilChange`.
    let id: String
    /// In the user's language. A tracker made from it is saved with this name.
    let name: String
    let iconName: String
    let reminderIntervalDays: Int
}

enum CategoryTemplates {

    static let templates: [CategorySeed: [TemplateItem]] = [
        .home: [
            item("home.hvacFilter", String(localized: "HVAC Filter", comment: "Template tracker"), "fan.fill", 90),
            item("home.smokeDetector", String(localized: "Smoke Detector Batteries", comment: "Template tracker"), "flame.fill", 180),
            item("home.gutters", String(localized: "Gutter Cleaning", comment: "Template tracker"), "drop.fill", 180),
            item("home.waterHeater", String(localized: "Water Heater Flush", comment: "Template tracker"), "drop.fill", 365),
            item("home.dryerVent", String(localized: "Dryer Vent Cleaning", comment: "Template tracker"), "wind", 365),
        ],
        .health: [
            item("health.dental", String(localized: "Dental Cleaning", comment: "Template tracker"), "heart.text.square.fill", 180),
            item("health.physical", String(localized: "Annual Physical", comment: "Template tracker"), "stethoscope", 365),
            item("health.eyeExam", String(localized: "Eye Exam", comment: "Template tracker"), "eye.fill", 365),
            item("health.fluShot", String(localized: "Flu Shot", comment: "Template tracker"), "cross.case.fill", 365),
        ],
        .car: [
            item("car.oilChange", String(localized: "Oil Change", comment: "Template tracker"), "oilcan.fill", 90),
            item("car.tireRotation", String(localized: "Tire Rotation", comment: "Template tracker"), "tire.fill", 180),
            item("car.airFilter", String(localized: "Air Filter", comment: "Template tracker"), "wind", 365),
            item("car.brakes", String(localized: "Brake Inspection", comment: "Template tracker"), "car.fill", 365),
        ],
        .personal: [
            item("personal.haircut", String(localized: "Haircut", comment: "Template tracker"), "scissors", 42),
            item("personal.deepClean", String(localized: "Deep Clean House", comment: "Template tracker"), "sparkles", 30),
            item("personal.bedding", String(localized: "Wash Bedding", comment: "Template tracker"), "bed.double.fill", 14),
        ],
        .social: [
            item("social.parents", String(localized: "Call Parents", comment: "Template tracker"), "phone.fill", 14),
            item("social.friend", String(localized: "Call Close Friend", comment: "Template tracker"), "phone.fill", 30),
            item("social.dateNight", String(localized: "Date Night", comment: "Template tracker"), "heart.fill", 14),
        ],
        .pets: [
            item("pets.fleaTick", String(localized: "Flea/Tick Treatment", comment: "Template tracker"), "pawprint.fill", 30),
            item("pets.heartworm", String(localized: "Heartworm Medication", comment: "Template tracker"), "pills.fill", 30),
            item("pets.vet", String(localized: "Vet Checkup", comment: "Template tracker"), "stethoscope", 365),
            item("pets.grooming", String(localized: "Grooming", comment: "Template tracker"), "scissors", 60),
        ],
    ]

    static func templates(for seed: CategorySeed?) -> [TemplateItem] {
        seed.flatMap { templates[$0] } ?? []
    }

    static func templates(for category: TrackerCategory) -> [TemplateItem] {
        templates(for: CategorySeed.of(category))
    }

    /// Each seed's templates under the first category that came from it, in order.
    /// Categories without templates are left out.
    static func groups(for categories: [TrackerCategory]) -> [(category: TrackerCategory, templates: [TemplateItem])] {
        var used: Set<CategorySeed> = []
        return categories.compactMap { category in
            guard let seed = CategorySeed.of(category), used.insert(seed).inserted else { return nil }
            let templates = templates(for: seed)
            return templates.isEmpty ? nil : (category, templates)
        }
    }

    /// By name alone, for callers that only have the name.
    static func templates(for categoryName: String) -> [TemplateItem] {
        templates(for: CategorySeed.named(categoryName))
    }

    private static func item(_ id: String, _ name: String, _ iconName: String, _ days: Int) -> TemplateItem {
        TemplateItem(id: id, name: name, iconName: iconName, reminderIntervalDays: days)
    }
}
