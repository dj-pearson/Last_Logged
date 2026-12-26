package com.pearsonmedia.lastlogged.util

import com.pearsonmedia.lastlogged.data.local.entity.TrackerItem
import java.time.Instant
import java.time.LocalDate
import java.time.LocalTime
import java.time.ZoneId
import java.time.temporal.ChronoUnit

/**
 * When a tracker's reminders fall. All of them go out at one time of day, the user's
 * reminder time, on these dates:
 *
 * - the day it's due, which is the interval counted in calendar days from the last log
 *   (or from the day it was created, if it was never logged);
 * - every day for the week after that;
 * - then once a week until it's logged.
 *
 * A snooze skips everything before the day it names and adds that day.
 */
object ReminderPlan {

    const val DAILY_FOR_DAYS = 7L
    private const val THEN_EVERY_DAYS = 7L

    fun dueDate(item: TrackerItem, zone: ZoneId): LocalDate? {
        val interval = item.reminderIntervalDays?.takeIf { it > 0 } ?: return null
        val from = Instant.ofEpochMilli(item.lastCompletedAt ?: item.createdAt)
        return from.atZone(zone).toLocalDate().plusDays(interval.toLong())
    }

    fun isDueOn(item: TrackerItem, day: LocalDate, zone: ZoneId): Boolean {
        val due = dueDate(item, zone) ?: return false
        return !item.isArchived && item.deletedAt == null && !day.isBefore(due)
    }

    fun remindsOn(item: TrackerItem, day: LocalDate, zone: ZoneId, snoozedTo: LocalDate? = null): Boolean {
        if (!isDueOn(item, day, zone)) return false
        if (snoozedTo != null) {
            if (day.isBefore(snoozedTo)) return false
            if (day == snoozedTo) return true
        }
        val overdueDays = ChronoUnit.DAYS.between(dueDate(item, zone), day)
        return overdueDays <= DAILY_FOR_DAYS || overdueDays % THEN_EVERY_DAYS == 0L
    }

    /** The first reminder after [now], or null if there will never be one. */
    fun next(
        item: TrackerItem,
        now: Instant,
        zone: ZoneId,
        time: LocalTime,
        snoozedTo: LocalDate? = null
    ): Instant? {
        val due = dueDate(item, zone) ?: return null
        if (item.isArchived || item.deletedAt != null) return null
        val today = now.atZone(zone).toLocalDate()
        var day = listOfNotNull(due, today, snoozedTo?.takeIf { it.isAfter(today) }).max()
        // At most a week of days can be skipped in a row.
        repeat(MAX_STEPS) {
            // atZone moves a time that a clock change skips to the next one that exists.
            val at = day.atTime(time).atZone(zone).toInstant()
            if (at.isAfter(now) && remindsOn(item, day, zone, snoozedTo)) return at
            day = day.plusDays(1)
        }
        return null
    }

    private const val MAX_STEPS = 9
}
