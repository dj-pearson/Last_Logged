package com.pearsonmedia.lastlogged.service

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import com.pearsonmedia.lastlogged.data.local.dao.TrackerItemDao
import com.pearsonmedia.lastlogged.data.local.entity.TrackerItem
import com.pearsonmedia.lastlogged.di.ApplicationScope
import com.pearsonmedia.lastlogged.util.ReminderPlan
import com.pearsonmedia.lastlogged.util.WidgetItems
import dagger.hilt.android.qualifiers.ApplicationContext
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import java.time.Clock
import java.time.DateTimeException
import java.time.Instant
import java.time.LocalDate
import java.time.LocalTime
import java.time.ZoneId
import javax.inject.Inject
import javax.inject.Singleton

/**
 * Keeps one alarm set for the next moment any tracker needs a reminder.
 *
 * Every reminder goes out at the same time of day, so one alarm covers them all
 * however many trackers there are. When it fires, whatever is due that day is shown and
 * the alarm moves on. [ReminderPlan] has the dates.
 *
 * The alarm is inexact (`setAndAllowWhileIdle`): it can arrive some minutes late on an
 * idle phone, which a daily reminder can afford and an exact-alarm permission can't be
 * justified for. A slot that has passed but hasn't been delivered is delivered by
 * whatever runs first, so rescheduling never swallows one.
 */
@Singleton
class ReminderScheduler @Inject constructor(
    @ApplicationContext private val context: Context,
    private val trackerItemDao: TrackerItemDao,
    private val secureStorageService: SecureStorageService,
    private val notificationService: NotificationService,
    @ApplicationScope private val scope: CoroutineScope
) {
    companion object {
        /** When the pending alarm is for. Zero when there is none. */
        internal const val KEY_NEXT_SLOT = "reminder_next_slot"
        private const val KEY_SNOOZES = "reminder_snoozes"
    }

    internal var clock: () -> Clock = Clock::systemDefaultZone

    private val alarmManager = context.getSystemService(AlarmManager::class.java)
    private val mutex = Mutex()

    /**
     * Follows the database, so creating, logging, undoing, archiving, deleting, a sync
     * and signing out are all covered without each having to remember. Call once at startup.
     */
    fun start() {
        scope.launch {
            trackerItemDao.getActiveItems().distinctUntilChanged().collect { reschedule(it) }
        }
    }

    /** For everything the database doesn't know: settings, the clock, a restart. */
    fun requestReschedule() {
        scope.launch { reschedule() }
    }

    suspend fun reschedule() = reschedule(trackerItemDao.getActiveItemsOnce())

    private suspend fun reschedule(items: List<TrackerItem>) = mutex.withLock {
        val clock = clock()
        val now = clock.instant()
        if (!secureStorageService.getRemindersEnabled()) {
            setAlarm(null)
            notificationService.dismiss(notificationService.shownTrackerIds())
            return@withLock
        }
        val snoozes = readSnoozes(items)

        val slot = secureStorageService.getLong(KEY_NEXT_SLOT)
        if (slot in 1..now.toEpochMilli()) deliver(items, snoozes, Instant.ofEpochMilli(slot), now, clock.zone)

        dismissSettled(items, now, clock.zone)

        val time = LocalTime.of(
            secureStorageService.getDefaultReminderHour(), secureStorageService.getDefaultReminderMinute()
        )
        setAlarm(items.mapNotNull { ReminderPlan.next(it, now, clock.zone, time, snoozes[it.id]) }.minOrNull())
    }

    /** Shows what's due on the day of [slot], or today's if the phone was off for days. */
    private fun deliver(
        items: List<TrackerItem>,
        snoozes: Map<String, LocalDate>,
        slot: Instant,
        now: Instant,
        zone: ZoneId
    ) {
        val days = listOf(slot, now).map { it.atZone(zone).toLocalDate() }.distinct()
        val due = items.filter { item ->
            ReminderPlan.isDueOn(item, days.last(), zone) &&
                days.any { ReminderPlan.remindsOn(item, it, zone, snoozes[item.id]) }
        }
        notificationService.showReminders(
            due.sortedByDescending { WidgetItems.overdueScore(it, now.toEpochMilli()) }, now, zone
        )
    }

    /** Takes down reminders for trackers that were logged, archived, deleted or switched off. */
    private fun dismissSettled(items: List<TrackerItem>, now: Instant, zone: ZoneId) {
        val today = now.atZone(zone).toLocalDate()
        val stillDue = items.filter { ReminderPlan.isDueOn(it, today, zone) }.map { it.id }.toSet()
        notificationService.dismiss(notificationService.shownTrackerIds() - stillDue)
    }

    private fun setAlarm(at: Instant?) {
        val intent = PendingIntent.getBroadcast(
            context,
            0,
            Intent(context, ReminderAlarmReceiver::class.java),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        if (at == null) alarmManager.cancel(intent)
        else alarmManager.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at.toEpochMilli(), intent)
        secureStorageService.setLong(KEY_NEXT_SLOT, at?.toEpochMilli() ?: 0)
    }

    /** Puts off a tracker's reminder until tomorrow's reminder time. */
    suspend fun snooze(trackerId: String) {
        val tomorrow = LocalDate.now(clock()).plusDays(1)
        mutex.withLock { writeSnoozes(readSnoozes(null) + (trackerId to tomorrow)) }
        notificationService.dismiss(listOf(trackerId))
        reschedule()
    }

    /** One preference for all of them: `id=epochDay` joined with commas. */
    private fun readSnoozes(items: List<TrackerItem>?): Map<String, LocalDate> {
        val saved = secureStorageService.getString(KEY_SNOOZES).orEmpty()
        val all = saved.split(',').mapNotNull { entry ->
            val (id, day) = entry.split('=').takeIf { it.size == 2 } ?: return@mapNotNull null
            try {
                id to LocalDate.ofEpochDay(day.toLong())
            } catch (e: NumberFormatException) {
                null
            } catch (e: DateTimeException) {
                null
            }
        }.toMap()
        if (items == null) return all
        // A snooze is finished once its day is over, or its tracker is gone.
        val today = LocalDate.now(clock())
        val ids = items.map { it.id }.toSet()
        val current = all.filter { (id, day) -> id in ids && !day.isBefore(today) }
        if (current != all) writeSnoozes(current)
        return current
    }

    private fun writeSnoozes(snoozes: Map<String, LocalDate>) = secureStorageService.setString(
        KEY_SNOOZES, snoozes.entries.joinToString(",") { "${it.key}=${it.value.toEpochDay()}" }
    )
}
