package com.pearsonmedia.lastlogged.service

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import com.pearsonmedia.lastlogged.R
import com.pearsonmedia.lastlogged.data.local.entity.TrackerItem
import com.pearsonmedia.lastlogged.ui.MainActivity
import com.pearsonmedia.lastlogged.util.AppLog
import com.pearsonmedia.lastlogged.util.DeepLinks
import dagger.hilt.android.qualifiers.ApplicationContext
import java.time.Instant
import java.time.ZoneId
import java.time.temporal.ChronoUnit
import javax.inject.Inject
import javax.inject.Singleton

/** Shows and removes notifications. [ReminderScheduler] decides when. */
@Singleton
class NotificationService @Inject constructor(
    @ApplicationContext private val context: Context,
    private val secureStorageService: SecureStorageService
) {
    companion object {
        private const val TAG = "NotificationService"

        /** The server's messages name this channel, so the id can't change. */
        const val CHANNEL_ID_REMINDERS = "tracker_reminders"
        private const val OLD_CHANNEL_ID_OVERFLOW = "tracker_overflow"

        private const val KEY_PERMISSION_ASKED = "notification_permission_asked"
        private const val GROUP_REMINDERS = "reminders"

        /** Each reminder is tagged with its tracker's id, so this can be shared. */
        const val REMINDER_ID = 1
        const val SUMMARY_ID = 2
        const val MESSAGE_ID = 3

        /** Android drops notifications past 50 per app. The summary says how many there are. */
        const val MAX_SHOWN = 20
    }

    private val manager = context.getSystemService(NotificationManager::class.java)

    init {
        createChannel()
    }

    private fun createChannel() {
        manager.createNotificationChannel(
            NotificationChannel(
                CHANNEL_ID_REMINDERS,
                context.getString(R.string.channel_reminders),
                NotificationManager.IMPORTANCE_DEFAULT
            ).apply { description = context.getString(R.string.channel_reminders_description) }
        )
        // Told people about a 64 reminder limit that no longer exists.
        manager.deleteNotificationChannel(OLD_CHANNEL_ID_OVERFLOW)
    }

    fun hasNotificationPermission(): Boolean = Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ||
        ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) ==
        PackageManager.PERMISSION_GRANTED

    /** False when the user has also turned the app or its channel off in system settings. */
    fun canNotify(): Boolean = hasNotificationPermission() &&
        NotificationManagerCompat.from(context).areNotificationsEnabled() &&
        manager.getNotificationChannel(CHANNEL_ID_REMINDERS)?.importance != NotificationManager.IMPORTANCE_NONE

    /** True until the user has been asked once, on phones where there's something to ask. */
    fun shouldAskForPermission(): Boolean =
        !hasNotificationPermission() && !secureStorageService.getBoolean(KEY_PERMISSION_ASKED)

    fun markPermissionAsked() = secureStorageService.setBoolean(KEY_PERMISSION_ASKED, true)

    /** [items] most overdue first. */
    fun showReminders(items: List<TrackerItem>, now: Instant, zone: ZoneId) {
        if (items.isEmpty() || !canNotify()) return
        items.take(MAX_SHOWN).forEach { notify(it.id, REMINDER_ID, reminder(it, now, zone)) }
        updateSummary(items.size)
    }

    private fun reminder(item: TrackerItem, now: Instant, zone: ZoneId): Notification {
        val days = item.lastCompletedAt?.let {
            ChronoUnit.DAYS.between(
                Instant.ofEpochMilli(it).atZone(zone).toLocalDate(),
                now.atZone(zone).toLocalDate()
            ).toInt()
        }
        val body = if (days == null) {
            context.getString(R.string.notification_never_logged)
        } else {
            context.resources.getQuantityString(R.plurals.notification_days_since, days, days)
        }
        return base()
            .setContentTitle(context.getString(R.string.notification_reminder_title, item.name))
            .setContentText(body)
            .setCategory(NotificationCompat.CATEGORY_REMINDER)
            .setContentIntent(openIntent(DeepLinks.trackerUri(item.id)))
            .setGroup(GROUP_REMINDERS)
            .addAction(action(R.string.log_now, ReminderActionReceiver.ACTION_LOG, item.id))
            .addAction(action(R.string.snooze, ReminderActionReceiver.ACTION_SNOOZE, item.id))
            .build()
    }

    private fun action(label: Int, action: String, trackerId: String) =
        NotificationCompat.Action.Builder(0, context.getString(label), actionIntent(action, trackerId))
            // With the app lock on, the lock screen shouldn't be a way around it.
            .setAuthenticationRequired(secureStorageService.biometricEnabled.value)
            .build()

    private fun actionIntent(action: String, trackerId: String): PendingIntent = PendingIntent.getBroadcast(
        context,
        0,
        // The URI is what makes one tracker's PendingIntent different from another's.
        Intent(action, Uri.parse(DeepLinks.trackerUri(trackerId)), context, ReminderActionReceiver::class.java),
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
    )

    /** One header for several reminders; it goes when fewer than two are left. */
    private fun updateSummary(count: Int = shownTrackerIds().size) {
        if (count < 2) {
            manager.cancel(SUMMARY_ID)
            return
        }
        notify(
            null,
            SUMMARY_ID,
            base()
                .setContentTitle(context.resources.getQuantityString(R.plurals.notification_summary, count, count))
                .setContentIntent(openIntent(DeepLinks.OVERDUE_URI))
                .setGroup(GROUP_REMINDERS)
                .setGroupSummary(true)
                .setGroupAlertBehavior(NotificationCompat.GROUP_ALERT_CHILDREN)
                .build()
        )
    }

    /** A message from the server, shown by the app because it's in the foreground. */
    fun showMessage(title: String, body: String, target: DeepLinks.Target?) {
        if (!canNotify()) return
        notify(
            null,
            MESSAGE_ID,
            base()
                .setContentTitle(title)
                .setContentText(body)
                .setStyle(NotificationCompat.BigTextStyle().bigText(body))
                .setContentIntent(openIntent(target?.let(DeepLinks::uriFor)))
                .build()
        )
    }

    private fun base() = NotificationCompat.Builder(context, CHANNEL_ID_REMINDERS)
        .setSmallIcon(R.drawable.ic_stat_reminder)
        .setColor(ContextCompat.getColor(context, R.color.brand))
        .setAutoCancel(true)

    private fun openIntent(uri: String?): PendingIntent = PendingIntent.getActivity(
        context,
        0,
        Intent(context, MainActivity::class.java)
            .setAction(Intent.ACTION_VIEW)
            .setData(uri?.let(Uri::parse))
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
    )

    private fun notify(tag: String?, id: Int, notification: Notification) {
        try {
            manager.notify(tag, id, notification)
        } catch (e: SecurityException) {
            AppLog.w(TAG, "Not allowed to notify", e)
        }
    }

    /** Trackers with a reminder in the notification shade right now. */
    fun shownTrackerIds(): Set<String> = manager.activeNotifications
        .filter { it.id == REMINDER_ID }.mapNotNull { it.tag }.toSet()

    fun dismiss(trackerIds: Collection<String>) {
        if (trackerIds.isEmpty()) return
        trackerIds.forEach { manager.cancel(it, REMINDER_ID) }
        // The system may still list what was cancelled a moment ago.
        updateSummary((shownTrackerIds() - trackerIds.toSet()).size)
    }

    /** For when the data they talk about has left this phone. */
    fun cancelAllNotifications() = manager.cancelAll()
}
