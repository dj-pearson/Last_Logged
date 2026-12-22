package com.pearsonmedia.lastlogged.util

import android.content.res.Resources
import com.pearsonmedia.lastlogged.R
import com.pearsonmedia.lastlogged.data.local.entity.TrackerItem
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.temporal.ChronoUnit
import java.util.concurrent.TimeUnit

/** How long ago something was, and how close it is to being due. */
object TimeFormatUtil {

    private const val DAYS_BEFORE_MONTHS = 60
    private const val MONTHS_BEFORE_YEARS = 24
    private const val DAYS_PER_MONTH = 30.44

    /** "12 days ago" */
    fun elapsed(resources: Resources, lastCompletedAt: Long?, now: Long = AppClock.now()): String {
        if (lastCompletedAt == null) return resources.getString(R.string.never_logged)

        val difference = now - lastCompletedAt
        val days = TimeUnit.MILLISECONDS.toDays(difference).toInt()
        val hours = TimeUnit.MILLISECONDS.toHours(difference).toInt()
        val minutes = TimeUnit.MILLISECONDS.toMinutes(difference).toInt()
        val months = (days / DAYS_PER_MONTH).toInt()
        val (plural, count) = when {
            days >= DAYS_BEFORE_MONTHS && months >= MONTHS_BEFORE_YEARS -> R.plurals.years_ago to months / 12
            days >= DAYS_BEFORE_MONTHS -> R.plurals.months_ago to months
            days > 0 -> R.plurals.days_ago to days
            hours > 0 -> R.plurals.hours_ago to hours
            minutes > 0 -> R.plurals.minutes_ago to minutes
            else -> return resources.getString(R.string.just_now)
        }
        return resources.getQuantityString(plural, count, count)
    }

    /** [NONE] is a tracker without a reminder: it can't be due. */
    enum class UrgencyLevel { NONE, GOOD, DUE_SOON, OVERDUE }

    fun urgencyLevel(item: TrackerItem, now: Long = AppClock.now()): UrgencyLevel =
        urgencyLevel(item.lastCompletedAt, item.reminderIntervalDays, now)

    /** The share of the interval after which a tracker counts as due soon. */
    const val DUE_SOON_FROM = 0.75

    private const val DAY_MS = 86_400_000.0

    /**
     * The rule in docs/platform-contract.md, worked out as `DueStatus.swift` does: due once the
     * whole interval has passed, due soon from three quarters of it. It's also due soon for all
     * of the calendar day it falls due, because [status] says "Due today" then. Never logged
     * counts as due at once, though the first notification waits one interval from the day the
     * tracker was created.
     */
    fun urgencyLevel(
        lastCompletedAt: Long?,
        reminderIntervalDays: Int?,
        now: Long = AppClock.now(),
        zone: ZoneId = ZoneId.systemDefault()
    ): UrgencyLevel {
        if (reminderIntervalDays == null || reminderIntervalDays <= 0) return UrgencyLevel.NONE
        if (lastCompletedAt == null) return UrgencyLevel.OVERDUE
        val daysLeft = daysUntilDue(lastCompletedAt, reminderIntervalDays, now, zone)
        val elapsed = (now - lastCompletedAt) / (reminderIntervalDays * DAY_MS)
        return when {
            daysLeft < 0 || elapsed >= 1 -> UrgencyLevel.OVERDUE
            daysLeft == 0 || elapsed >= DUE_SOON_FROM -> UrgencyLevel.DUE_SOON
            else -> UrgencyLevel.GOOD
        }
    }

    fun isOverdue(item: TrackerItem, now: Long = AppClock.now()): Boolean =
        urgencyLevel(item, now) == UrgencyLevel.OVERDUE

    /** The urgency in words: "4 days overdue", "Due tomorrow", "No reminder". */
    fun status(
        resources: Resources,
        lastCompletedAt: Long?,
        reminderIntervalDays: Int?,
        now: Long = AppClock.now(),
        zone: ZoneId = ZoneId.systemDefault()
    ): String {
        if (reminderIntervalDays == null) return resources.getString(R.string.no_reminder)
        if (lastCompletedAt == null) return resources.getString(R.string.status_first_log)
        val daysLeft = daysUntilDue(lastCompletedAt, reminderIntervalDays, now, zone)
        return when {
            daysLeft < 0 -> resources.getQuantityString(R.plurals.status_overdue, -daysLeft, -daysLeft)
            daysLeft == 0 -> resources.getString(R.string.status_due_today)
            daysLeft == 1 -> resources.getString(R.string.status_due_tomorrow)
            else -> resources.getQuantityString(R.plurals.status_due_in, daysLeft, daysLeft)
        }
    }

    /** In calendar days, like [ReminderPlan]. Negative once it's overdue. */
    private fun daysUntilDue(lastCompletedAt: Long, interval: Int, now: Long, zone: ZoneId): Int {
        val daysSince = ChronoUnit.DAYS.between(dateOf(lastCompletedAt, zone), dateOf(now, zone))
        return (interval - daysSince).toInt()
    }

    private fun dateOf(millis: Long, zone: ZoneId): LocalDate = Instant.ofEpochMilli(millis).atZone(zone).toLocalDate()
}
