package com.pearsonmedia.lastlogged.util

data class TrackerTemplate(
    val name: String,
    val iconName: String,
    val reminderIntervalDays: Int
)

/** A template picked by the user, with the starter category it belongs to. */
data class TemplateChoice(val category: String, val template: TrackerTemplate) {
    /** Templates have no id, so a tracker counts as added while it keeps the name. */
    fun matches(trackerName: String): Boolean = template.name.equals(trackerName.trim(), ignoreCase = true)
}

/** Starter content. Icons are SF Symbol names and colors match the iOS app, since both sync. */
object CategoryTemplates {

    val all: List<TemplateChoice>
        get() = defaultCategories.flatMap { category ->
            templatesFor(category.name).map { TemplateChoice(category.name, it) }
        }

    val defaultCategories = listOf(
        CategoryTemplate("Home Maintenance", "house.fill", "#4A90D9"),
        CategoryTemplate("Health & Wellness", "heart.fill", "#E74C3C"),
        CategoryTemplate("Car Care", "car.fill", "#F39C12"),
        CategoryTemplate("Personal Care", "person.fill", "#9B59B6"),
        CategoryTemplate("Social & Family", "person.2.fill", "#2ECC71"),
        CategoryTemplate("Pet Care", "pawprint.fill", "#1ABC9C")
    )

    data class CategoryTemplate(
        val name: String,
        val iconName: String,
        val colorHex: String
    )

    fun templatesFor(categoryName: String): List<TrackerTemplate> = when (categoryName) {
        "Home Maintenance" -> listOf(
            TrackerTemplate("HVAC Filter", "fan.fill", 90),
            TrackerTemplate("Smoke Detector Batteries", "flame.fill", 180),
            TrackerTemplate("Gutter Cleaning", "house.fill", 180),
            TrackerTemplate("Dryer Vent Cleaning", "wind", 365),
            TrackerTemplate("Water Heater Flush", "drop.fill", 365)
        )
        "Health & Wellness" -> listOf(
            TrackerTemplate("Dental Checkup", "heart.text.square.fill", 180),
            TrackerTemplate("Eye Exam", "eye.fill", 365),
            TrackerTemplate("Physical Exam", "stethoscope", 365),
            TrackerTemplate("Flu Shot", "cross.case.fill", 365)
        )
        "Car Care" -> listOf(
            TrackerTemplate("Oil Change", "oilcan.fill", 90),
            TrackerTemplate("Tire Rotation", "tire.fill", 180),
            TrackerTemplate("Air Filter", "wind", 365),
            TrackerTemplate("Brake Inspection", "car.fill", 365)
        )
        "Personal Care" -> listOf(
            TrackerTemplate("Haircut", "scissors", 42),
            TrackerTemplate("Toothbrush Replacement", "sparkles", 90),
            TrackerTemplate("Contact Lens Replacement", "eye.fill", 30)
        )
        "Social & Family" -> listOf(
            TrackerTemplate("Call Parents", "phone.fill", 7),
            TrackerTemplate("Date Night", "fork.knife", 14),
            TrackerTemplate("Friend Hangout", "person.2.fill", 30)
        )
        "Pet Care" -> listOf(
            TrackerTemplate("Vet Checkup", "stethoscope", 365),
            TrackerTemplate("Flea/Tick Treatment", "pawprint.fill", 30),
            TrackerTemplate("Nail Trimming", "scissors", 30),
            TrackerTemplate("Heartworm Prevention", "pills.fill", 30)
        )
        else -> emptyList()
    }

    /** A few with short and long intervals, for showing what the list looks like. */
    val examples: List<Pair<CategoryTemplate, TrackerTemplate>> =
        listOf("Car Care", "Personal Care", "Social & Family").map { name ->
            defaultCategories.first { it.name == name } to templatesFor(name).first()
        }
}
