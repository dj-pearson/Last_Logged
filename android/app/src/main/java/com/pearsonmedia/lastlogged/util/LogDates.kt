package com.pearsonmedia.lastlogged.util

import java.time.Instant
import java.time.LocalDate
import java.time.LocalTime
import java.time.ZoneId
import java.time.ZoneOffset

/**
 * Material's date picker speaks UTC: a day is its midnight in UTC, wherever the user
 * is. Passing it a timestamp, or using what it returns as one, is off by a day for
 * half the world. These convert between that and the user's own calendar.
 */
object LogDates {

    fun toPickerMillis(date: LocalDate): Long = date.atStartOfDay(ZoneOffset.UTC).toInstant().toEpochMilli()

    fun fromPickerMillis(millis: Long): LocalDate = Instant.ofEpochMilli(millis).atZone(ZoneOffset.UTC).toLocalDate()

    fun toEpochMillis(date: LocalDate, time: LocalTime, zone: ZoneId): Long =
        date.atTime(time).atZone(zone).toInstant().toEpochMilli()
}
