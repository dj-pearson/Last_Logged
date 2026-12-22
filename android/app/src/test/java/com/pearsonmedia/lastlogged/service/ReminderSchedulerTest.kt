package com.pearsonmedia.lastlogged.service

import android.Manifest
import android.app.AlarmManager
import android.app.Application
import android.app.Notification
import android.app.NotificationManager
import android.content.Intent
import android.net.Uri
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.pearsonmedia.lastlogged.data.local.entity.TrackerItem
import com.pearsonmedia.lastlogged.data.repository.TrackerRepository
import com.pearsonmedia.lastlogged.sync.inMemoryDatabase
import com.pearsonmedia.lastlogged.util.DeepLinks
import io.mockk.mockk
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Shadows.shadowOf
import java.time.Clock
import java.time.Instant
import java.time.LocalDateTime
import java.time.ZoneId

/** Real Room, real settings, real notifications; Robolectric's AlarmManager records the alarm. */
@RunWith(AndroidJUnit4::class)
class ReminderSchedulerTest {

    private val context = ApplicationProvider.getApplicationContext<Application>()
    private val alarms = shadowOf(context.getSystemService(AlarmManager::class.java))
    private val shade = context.getSystemService(NotificationManager::class.java)
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private val storage = SecureStorageService(context)
    private val notifications = NotificationService(context, storage)
    private val db = inMemoryDatabase()
    private val repository = TrackerRepository(db, mockk(relaxed = true), { true }) { }
    private val scheduler = ReminderScheduler(context, db.trackerItemDao(), storage, notifications, scope)

    private var zone = ZoneId.of("America/New_York")
    private lateinit var now: LocalDateTime

    @Before
    fun setUp() {
        shadowOf(context).grantPermissions(Manifest.permission.POST_NOTIFICATIONS)
        setTime("2026-05-01T12:00")
        repository.clock = { instant().toEpochMilli() }
        scheduler.clock = { Clock.fixed(instant(), zone) }
    }

    @After
    fun tearDown() {
        scope.cancel()
        db.close()
        storage.clearAll()
        shade.cancelAll()
    }

    private fun setTime(text: String) {
        now = LocalDateTime.parse(text)
    }

    private fun instant(): Instant = now.atZone(zone).toInstant()
    private fun nextAlarm(): LocalDateTime? = alarms.peekNextScheduledAlarm()
        ?.let { LocalDateTime.ofInstant(Instant.ofEpochMilli(it.triggerAtMs), zone) }

    private suspend fun waitForAlarm(expected: String?) {
        val target = expected?.let(LocalDateTime::parse)
        try {
            withTimeout(5_000) { while (nextAlarm() != target) delay(10) }
        } catch (e: kotlinx.coroutines.TimeoutCancellationException) {
            assertEquals(target, nextAlarm())
        }
        assertTrue("never more than one alarm", alarms.scheduledAlarms.size <= 1)
    }

    private fun shown() = notifications.shownTrackerIds()
    private suspend fun tracker(name: String = "Filter", days: Int? = 10): TrackerItem =
        repository.createItem(name, null, days, "air")

    /** What the system does when the alarm goes off. */
    private suspend fun fireAt(time: String) {
        setTime(time)
        scheduler.reschedule()
    }

    @Test
    fun `create, log, undo, archive and delete each move the alarm`() = runBlocking {
        scheduler.start()
        val item = tracker()
        waitForAlarm("2026-05-11T09:00")
        setTime("2026-05-05T12:00")
        val log = repository.logCompletion(item.id)
        waitForAlarm("2026-05-15T09:00")
        repository.deleteLog(log.id)
        waitForAlarm("2026-05-11T09:00")
        val other = tracker("Sooner", days = 2)
        waitForAlarm("2026-05-07T09:00")
        repository.archiveItem(other.id)
        waitForAlarm("2026-05-11T09:00")
        repository.updateItem(item.copy(reminderIntervalDays = null))
        waitForAlarm(null)
        repository.updateItem(item.copy(reminderIntervalDays = 20))
        waitForAlarm("2026-05-21T09:00")
        repository.deleteItem(item.id)
        waitForAlarm(null)
    }

    @Test
    fun `the switch, the time of day and the time zone reschedule`() = runBlocking {
        tracker()
        scheduler.reschedule()
        waitForAlarm("2026-05-11T09:00")
        storage.setDefaultReminderHour(18)
        storage.setDefaultReminderMinute(30)
        scheduler.requestReschedule()
        waitForAlarm("2026-05-11T18:30")
        storage.setRemindersEnabled(false)
        scheduler.requestReschedule()
        waitForAlarm(null)
        storage.setRemindersEnabled(true)
        zone = ZoneId.of("Asia/Tokyo") // already 2 May there when it was created
        now = LocalDateTime.parse("2026-05-02T12:00")
        scheduler.requestReschedule()
        waitForAlarm("2026-05-12T18:30")
    }

    @Test
    fun `a restart sets the alarm again and delivers what was missed`() = runBlocking {
        val item = tracker()
        scheduler.reschedule()
        // A reboot drops alarms but not settings.
        context.getSystemService(AlarmManager::class.java).cancel(alarms.scheduledAlarms.single().operation!!)
        assertNull(nextAlarm())
        setTime("2026-05-11T14:00")
        boot(Intent.ACTION_BOOT_COMPLETED)
        waitForAlarm("2026-05-12T09:00")
        assertEquals(setOf(item.id), shown())
    }

    private val sync = io.mockk.mockk<SyncService>(relaxed = true)

    private fun boot(action: String) {
        val receiver = BootCompletedReceiver()
        receiver.reminderScheduler = scheduler
        receiver.syncService = sync
        receiver.scope = scope
        // Hilt's generated superclass injects in onReceive, which needs the real application.
        receiver.handle(Intent(action))
    }

    @Test
    fun `other broadcasts are ignored`() = runBlocking {
        tracker()
        boot("com.example.OTHER")
        delay(100)
        assertNull(nextAlarm())
        boot(Intent.ACTION_BOOT_COMPLETED)
        io.mockk.verify(exactly = 0) { sync.onLocalChange() }
        boot(Intent.ACTION_TIMEZONE_CHANGED)
        io.mockk.verify(exactly = 1) { sync.onLocalChange() }
        waitForAlarm("2026-05-11T09:00")
    }

    @Test
    fun `an overdue tracker keeps reminding and stays in the shade until it's logged`() = runBlocking {
        val item = tracker()
        val other = tracker("Other", days = 30)
        scheduler.reschedule()
        fireAt("2026-05-11T09:03") // inexact, so a little late
        assertEquals(setOf(item.id), shown())
        waitForAlarm("2026-05-12T09:00")

        // Unrelated changes leave it alone and don't post it again.
        val posted = shade.activeNotifications.single().postTime
        repository.logCompletion(other.id)
        scheduler.reschedule()
        assertEquals(setOf(item.id), shown())
        assertEquals(posted, shade.activeNotifications.single().postTime)

        shade.cancelAll()
        fireAt("2026-05-12T09:00")
        assertEquals("reminds again without the app being opened", setOf(item.id), shown())

        repository.logCompletion(item.id)
        scheduler.reschedule()
        assertEquals(emptySet<String>(), shown())
    }

    @Test
    fun `turning reminders off clears the shade`() = runBlocking {
        tracker()
        scheduler.reschedule()
        fireAt("2026-05-11T09:00")
        assertEquals(1, shown().size)
        storage.setRemindersEnabled(false)
        scheduler.reschedule()
        assertEquals(0, shown().size)
    }

    @Test
    fun `several at once are grouped under a summary that opens what's overdue`() = runBlocking {
        val items = (1..70).map { tracker("Tracker $it") }
        scheduler.reschedule()
        fireAt("2026-05-11T09:00")
        assertEquals(NotificationService.MAX_SHOWN, shown().size)
        val summary = shade.activeNotifications.single { it.id == NotificationService.SUMMARY_ID }.notification
        assertEquals("70 trackers are due", summary.extras.getString(Notification.EXTRA_TITLE))
        assertEquals(DeepLinks.OVERDUE_URI, shadowOf(summary.contentIntent).savedIntent.dataString)
        assertTrue(shade.activeNotifications.all { it.notification.group == summary.group })

        notifications.dismiss(items.map { it.id })
        assertEquals("the header doesn't stay behind", 0, shade.activeNotifications.size)
    }

    @Test
    fun `a reminder opens its tracker and carries both actions`() = runBlocking {
        val item = tracker()
        scheduler.reschedule()
        fireAt("2026-05-11T09:00")
        val notification = shade.activeNotifications.single().notification
        assertEquals("tracker_reminders", notification.channelId)
        assertEquals(DeepLinks.trackerUri(item.id), shadowOf(notification.contentIntent).savedIntent.dataString)
        assertEquals(listOf("Log now", "Snooze"), notification.actions.map { it.title.toString() })
        assertTrue(notification.actions.none { it.isAuthenticationRequired })
        assertEquals(com.pearsonmedia.lastlogged.R.drawable.ic_stat_reminder, notification.smallIcon.resId)
        assertEquals("Tracker reminders", shade.getNotificationChannel("tracker_reminders").name)
    }

    private fun act(action: String, item: TrackerItem) {
        val receiver = ReminderActionReceiver()
        receiver.repository = repository
        receiver.reminderScheduler = scheduler
        receiver.notificationService = notifications
        receiver.scope = scope
        receiver.handle(Intent(action, Uri.parse(DeepLinks.trackerUri(item.id))))
    }

    @Test
    fun `log now records it and clears the reminder without the app`() = runBlocking {
        val item = tracker()
        scheduler.reschedule()
        fireAt("2026-05-11T09:00")
        act(ReminderActionReceiver.ACTION_LOG, item)
        assertEquals(emptySet<String>(), shown())
        waitForAlarm("2026-05-21T09:00")
        assertEquals(instant().toEpochMilli(), repository.getItemById(item.id)!!.lastCompletedAt)
    }

    @Test
    fun `snooze waits until tomorrow and logs nothing`() = runBlocking {
        val item = tracker()
        // Weekly by now, so tomorrow wouldn't have been a reminder day.
        setTime("2026-05-25T08:00")
        scheduler.reschedule()
        fireAt("2026-05-25T09:00")
        assertEquals(setOf(item.id), shown())
        act(ReminderActionReceiver.ACTION_SNOOZE, item)
        waitForAlarm("2026-05-26T09:00")
        assertEquals(emptySet<String>(), shown())
        assertNull(repository.getItemById(item.id)!!.lastCompletedAt)
        fireAt("2026-05-26T09:00")
        assertEquals(setOf(item.id), shown())
    }

    @Test
    fun `without permission nothing is shown and nothing breaks`() = runBlocking {
        shadowOf(context).denyPermissions(Manifest.permission.POST_NOTIFICATIONS)
        assertFalse(notifications.canNotify())
        assertTrue(notifications.shouldAskForPermission())
        notifications.markPermissionAsked()
        assertFalse("asked once only", notifications.shouldAskForPermission())
        tracker()
        scheduler.reschedule()
        fireAt("2026-05-11T09:00")
        assertEquals(0, shown().size)
        waitForAlarm("2026-05-12T09:00")
    }

    @Test
    fun `the manifest asks for no exact alarm permission`() {
        val requested = context.packageManager
            .getPackageInfo(context.packageName, android.content.pm.PackageManager.GET_PERMISSIONS).requestedPermissions
        assertTrue(requested!!.none { "EXACT_ALARM" in it })
        assertTrue(Manifest.permission.POST_NOTIFICATIONS in requested)
    }
}
