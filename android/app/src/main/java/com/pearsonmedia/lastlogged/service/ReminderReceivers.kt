package com.pearsonmedia.lastlogged.service

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import com.pearsonmedia.lastlogged.data.repository.TrackerRepository
import com.pearsonmedia.lastlogged.di.ApplicationScope
import com.pearsonmedia.lastlogged.util.AppLog
import com.pearsonmedia.lastlogged.util.DeepLinks
import dagger.hilt.android.AndroidEntryPoint
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch
import javax.inject.Inject

/** Keeps the broadcast, and with it the process, alive until [block] is done. */
internal fun BroadcastReceiver.runAsync(scope: CoroutineScope, tag: String, block: suspend () -> Unit) {
    val pending = goAsync()
    scope.launch {
        try {
            block()
        } catch (e: Exception) {
            AppLog.w(tag, "Broadcast failed", e)
        } finally {
            // Null when a test calls onReceive directly.
            pending?.finish()
        }
    }
}

/** The reminder alarm. The scheduler finds the slot in the past and delivers it. */
@AndroidEntryPoint
class ReminderAlarmReceiver : BroadcastReceiver() {

    @Inject lateinit var reminderScheduler: ReminderScheduler
    @Inject @ApplicationScope lateinit var scope: CoroutineScope

    override fun onReceive(context: Context, intent: Intent) =
        runAsync(scope, "ReminderAlarm") { reminderScheduler.reschedule() }
}

/** The buttons on a reminder. Neither opens the app. */
@AndroidEntryPoint
class ReminderActionReceiver : BroadcastReceiver() {

    @Inject lateinit var repository: TrackerRepository
    @Inject lateinit var reminderScheduler: ReminderScheduler
    @Inject lateinit var notificationService: NotificationService
    @Inject @ApplicationScope lateinit var scope: CoroutineScope

    override fun onReceive(context: Context, intent: Intent) = handle(intent)

    internal fun handle(intent: Intent) {
        val trackerId = (DeepLinks.parse(intent.data) as? DeepLinks.Target.TrackerDetail)?.trackerId ?: return
        // First, so a second tap has nothing to hit.
        notificationService.dismiss(listOf(trackerId))
        runAsync(scope, "ReminderAction") {
            when (intent.action) {
                ACTION_LOG -> if (repository.getItemById(trackerId)?.isArchived == false) {
                    // Refreshes the widget and asks for a sync as well.
                    repository.logCompletion(trackerId)
                    reminderScheduler.reschedule()
                }
                ACTION_SNOOZE -> reminderScheduler.snooze(trackerId)
            }
        }
    }

    companion object {
        const val ACTION_LOG = "com.pearsonmedia.lastlogged.LOG"
        const val ACTION_SNOOZE = "com.pearsonmedia.lastlogged.SNOOZE"
    }
}
