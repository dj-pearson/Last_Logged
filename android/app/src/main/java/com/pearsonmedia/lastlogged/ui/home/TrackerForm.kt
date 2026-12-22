package com.pearsonmedia.lastlogged.ui.home

import com.pearsonmedia.lastlogged.data.local.entity.TrackerItem
import com.pearsonmedia.lastlogged.ui.components.TrackerIcons
import com.pearsonmedia.lastlogged.util.InputSanitizer
import java.io.Serializable

/** The units iOS offers, counted in days the same way. */
enum class ReminderUnit(val days: Int) {
    DAYS(1), WEEKS(7), MONTHS(30);

    companion object {
        /** The largest unit [days] is a whole number of, as iOS picks it. */
        fun of(days: Int): ReminderUnit = entries.last { days % it.days == 0 }
    }
}

/** What's typed into the tracker form. Serializable so it outlives the process. */
data class TrackerForm(
    val name: String = "",
    val categoryId: String? = null,
    val iconName: String = TrackerIcons.DEFAULT,
    val remind: Boolean = true,
    /** Text, so the field can be empty while someone types a new number. */
    val every: String = "1",
    val unit: ReminderUnit = ReminderUnit.MONTHS
) : Serializable {

    /** Null if the number is missing or the result is outside what the server accepts. */
    val intervalDays: Int?
        get() = every.toLongOrNull()?.takeIf { it in 1..MAX_INTERVAL_DAYS }?.times(unit.days)?.takeIf { it in 1..MAX_INTERVAL_DAYS }?.toInt()

    val isReminderValid: Boolean get() = !remind || intervalDays != null

    val isValid: Boolean
        get() = isReminderValid && categoryId != null && InputSanitizer.sanitizeTrackerName(name).isNotEmpty()

    companion object {
        private const val serialVersionUID = 1L
        const val MAX_INTERVAL_DAYS = 3650L

        fun of(item: TrackerItem): TrackerForm {
            val days = item.reminderIntervalDays
            val unit = days?.let(ReminderUnit::of) ?: ReminderUnit.MONTHS
            return TrackerForm(
                name = item.name,
                categoryId = item.categoryId,
                iconName = item.iconName,
                remind = days != null,
                every = days?.let { it / unit.days }?.toString() ?: "1",
                unit = unit
            )
        }
    }
}
