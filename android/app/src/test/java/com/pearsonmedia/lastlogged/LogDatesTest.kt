package com.pearsonmedia.lastlogged

import com.pearsonmedia.lastlogged.util.LogDates
import org.junit.Assert.assertEquals
import org.junit.Test
import java.time.Instant
import java.time.LocalDate
import java.time.LocalTime
import java.time.ZoneId

class LogDatesTest {

    private val day = LocalDate.of(2026, 1, 15)

    private fun roundTrip(zone: String, time: LocalTime, expected: String) {
        // What the picker returns for the 15th is the same everywhere.
        val picked = Instant.parse("2026-01-15T00:00:00Z").toEpochMilli()
        assertEquals(day, LogDates.fromPickerMillis(picked))
        assertEquals(picked, LogDates.toPickerMillis(day))
        val at = LogDates.toEpochMillis(LogDates.fromPickerMillis(picked), time, ZoneId.of(zone))
        assertEquals(Instant.parse(expected), Instant.ofEpochMilli(at))
        assertEquals(day, Instant.ofEpochMilli(at).atZone(ZoneId.of(zone)).toLocalDate())
    }

    @Test
    fun `the day picked is the day saved west and east of UTC`() {
        roundTrip("America/Los_Angeles", LocalTime.of(21, 30), "2026-01-16T05:30:00Z") // UTC-8
        roundTrip("America/Los_Angeles", LocalTime.of(0, 5), "2026-01-15T08:05:00Z")
        roundTrip("Pacific/Auckland", LocalTime.of(0, 5), "2026-01-14T11:05:00Z") // UTC+13
        roundTrip("Pacific/Auckland", LocalTime.of(23, 55), "2026-01-15T10:55:00Z")
    }
}
