package com.pearsonmedia.lastlogged

import android.content.Context
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.pearsonmedia.lastlogged.util.ReminderUnit
import com.pearsonmedia.lastlogged.util.TimeFormatUtil
import com.pearsonmedia.lastlogged.util.TimeFormatUtil.UrgencyLevel
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import java.time.Instant
import java.time.ZoneId

@RunWith(AndroidJUnit4::class)
class TimeFormatUtilTest {

    private val resources = ApplicationProvider.getApplicationContext<Context>().resources
    private val now = Instant.parse("2026-12-14T09:30:00Z").toEpochMilli()
    private val utc = ZoneId.of("UTC")
    private val minute = 60_000L
    private val hour = 60 * minute
    private val day = 24 * hour

    private fun elapsed(ago: Long) = TimeFormatUtil.elapsed(resources, now - ago, now)
    private fun level(ago: Long?, every: Int?, zone: ZoneId = utc) =
        TimeFormatUtil.urgencyLevel(ago?.let { now - it }, every, now, zone)

    private fun status(ago: Long?, every: Int?, zone: ZoneId = utc) =
        TimeFormatUtil.status(resources, ago?.let { now - it }, every, now, zone)

    @Test
    fun `elapsed time picks the unit people would use`() {
        assertEquals("Not logged yet", TimeFormatUtil.elapsed(resources, null, now))
        assertEquals("Just now", elapsed(10_000))
        assertEquals("1 minute ago", elapsed(minute))
        assertEquals("5 minutes ago", elapsed(5 * minute))
        assertEquals("3 hours ago", elapsed(3 * hour))
        assertEquals("1 day ago", elapsed(day))
        assertEquals("59 days ago", elapsed(59 * day))
        assertEquals("3 months ago", elapsed(94 * day))
        assertEquals("23 months ago", elapsed(720 * day))
        assertEquals("2 years ago", elapsed(740 * day))
    }

    @Test
    fun `an interval reads in the largest unit that fits`() {
        fun every(days: Int?) = ReminderUnit.describe(resources, days)
        assertEquals("No reminder", every(null))
        assertEquals("No reminder", every(0))
        assertEquals("Every day", every(1))
        assertEquals("Every 10 days", every(10))
        assertEquals("Every week", every(7))
        assertEquals("Every 6 weeks", every(42))
        assertEquals("Every 3 months", every(90))
        assertEquals("Every 6 months", every(180))
        assertEquals("Every year", every(365))
        assertEquals("Every 2 years", every(730))
        assertEquals("Every 45 days", every(45))
    }

    @Test
    fun `urgency goes from good to due soon to overdue`() {
        assertEquals(UrgencyLevel.GOOD, level(day, 30))
        val threeQuarters = 22 * day + 12 * hour
        assertEquals(UrgencyLevel.GOOD, level(threeQuarters - 1, 30))
        assertEquals("75 percent of the interval", UrgencyLevel.DUE_SOON, level(threeQuarters, 30))
        assertEquals(UrgencyLevel.DUE_SOON, level(29 * day, 30))
        assertEquals(UrgencyLevel.DUE_SOON, level(30 * day - 1, 30))
        assertEquals("100 percent of the interval", UrgencyLevel.OVERDUE, level(30 * day, 30))
        assertEquals(UrgencyLevel.OVERDUE, level(40 * day, 30))
    }

    @Test
    fun `never logged is due, and nothing is due without a reminder`() {
        assertEquals(UrgencyLevel.OVERDUE, level(null, 30))
        assertEquals(UrgencyLevel.NONE, level(null, null))
        assertEquals(UrgencyLevel.NONE, level(400 * day, null))
    }

    @Test
    fun `days are counted on the phone's calendar`() {
        // 22 hours ago was yesterday in UTC, and still the same day in Honolulu (23:30 back to 01:30).
        assertEquals("Due today", status(22 * hour, 1))
        assertEquals("Due tomorrow", status(22 * hour, 1, ZoneId.of("Pacific/Honolulu")))
    }

    @Test
    fun `the color never disagrees with the words`() {
        // Logged at 23:30 the day before yesterday, so 34 hours of a 2-day interval: 71 percent.
        assertEquals("Due today", status(34 * hour, 2))
        assertEquals("the day it falls due", UrgencyLevel.DUE_SOON, level(34 * hour, 2))
        // Logged at 23:30 three days ago: the due day is over before 48 hours are.
        val fiveInTheMorning = now - 270 * minute
        val last = fiveInTheMorning - (2 * day + 5 * hour + 30 * minute)
        assertEquals("1 day overdue", TimeFormatUtil.status(resources, last, 2, fiveInTheMorning, utc))
        assertEquals(UrgencyLevel.OVERDUE, TimeFormatUtil.urgencyLevel(last, 2, fiveInTheMorning, utc))
        assertEquals("Due today", TimeFormatUtil.status(resources, fiveInTheMorning - 6 * hour, 1, fiveInTheMorning, utc))
        assertEquals(UrgencyLevel.DUE_SOON, TimeFormatUtil.urgencyLevel(fiveInTheMorning - 6 * hour, 1, fiveInTheMorning, utc))
    }

    @Test
    fun `the status says it in words`() {
        assertEquals("No reminder", status(3 * day, null))
        assertEquals("Due for its first log", status(null, 30))
        assertEquals("Due in 29 days", status(day, 30))
        assertEquals("Due tomorrow", status(29 * day, 30))
        assertEquals("Due today", status(30 * day, 30))
        assertEquals("1 day overdue", status(31 * day, 30))
        assertEquals("4 days overdue", status(34 * day, 30))
    }
}
