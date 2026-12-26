package com.pearsonmedia.lastlogged

import com.pearsonmedia.lastlogged.data.local.entity.TrackerItem
import com.pearsonmedia.lastlogged.util.ReminderPlan
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import java.time.Instant
import java.time.LocalDate
import java.time.LocalTime
import java.time.ZoneId

class ReminderPlanTest {

    private val zone = ZoneId.of("America/New_York")
    private val nine = LocalTime.of(9, 0)

    private fun at(text: String): Instant = java.time.LocalDateTime.parse(text).atZone(zone).toInstant()

    private fun item(last: String?, interval: Int? = 10, archived: Boolean = false) = TrackerItem(
        id = "i", name = "Filter", reminderIntervalDays = interval, isArchived = archived,
        createdAt = at("2026-03-01T12:00").toEpochMilli(), lastCompletedAt = last?.let { at(it).toEpochMilli() }
    )

    private fun next(item: TrackerItem, now: String, snoozedTo: String? = null) =
        ReminderPlan.next(item, at(now), zone, nine, snoozedTo?.let(LocalDate::parse))

    @Test
    fun `the first reminder is on the due day at the user's time`() {
        // Logged late in the evening, and across the change to summer time on 8 March.
        assertEquals(at("2026-03-15T09:00"), next(item("2026-03-05T23:30"), "2026-03-06T08:00"))
        assertEquals("counts from creation until it's logged", at("2026-03-11T09:00"), next(item(null), "2026-03-02T08:00"))
        assertNull(next(item(null, interval = null), "2026-03-02T08:00"))
        assertNull(next(item(null, archived = true), "2026-03-02T08:00"))
    }

    @Test
    fun `overdue means daily for a week and weekly after that`() {
        val item = item("2026-03-05T12:00") // due on the 15th
        val days = generateSequence(at("2026-03-15T08:59")) { ReminderPlan.next(item, it, zone, nine) }
            .drop(1).take(11).map { it.atZone(zone).toLocalDate().dayOfMonth }.toList()
        assertEquals(listOf(15, 16, 17, 18, 19, 20, 21, 22, 29, 5, 12), days)
    }

    @Test
    fun `a snooze moves the next one to its day`() {
        val item = item("2026-03-05T12:00")
        assertEquals(at("2026-03-16T09:00"), next(item, "2026-03-15T08:00", snoozedTo = "2026-03-16"))
        // In the weekly phase the snoozed day isn't a reminder day by itself.
        assertEquals(at("2026-03-30T09:00"), next(item, "2026-03-29T10:00", snoozedTo = "2026-03-30"))
        assertEquals(at("2026-04-05T09:00"), next(item, "2026-03-30T09:00", snoozedTo = "2026-03-30"))
    }
}
