package com.pearsonmedia.lastlogged.util

import android.content.res.Resources
import com.pearsonmedia.lastlogged.R

/** The units iOS offers, counted in days the same way. */
enum class ReminderUnit(val days: Int, val label: Int, private val every: Int) {
    DAYS(1, R.string.unit_days, R.plurals.every_days),
    WEEKS(7, R.string.unit_weeks, R.plurals.every_weeks),
    MONTHS(30, R.string.unit_months, R.plurals.every_months),
    YEARS(365, R.string.unit_years, R.plurals.every_years);

    companion object {
        /** The largest unit [days] is a whole number of, as iOS picks it. */
        fun of(days: Int): ReminderUnit = entries.last { days % it.days == 0 }

        /** "Every 3 months" for 90 days, or "No reminder". */
        fun describe(resources: Resources, days: Int?): String {
            if (days == null || days <= 0) return resources.getString(R.string.no_reminder)
            val unit = of(days)
            val count = days / unit.days
            return resources.getQuantityString(unit.every, count, count)
        }
    }
}
