package com.pearsonmedia.lastlogged.service

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import com.pearsonmedia.lastlogged.di.ApplicationScope
import dagger.hilt.android.AndroidEntryPoint
import kotlinx.coroutines.CoroutineScope
import javax.inject.Inject

/**
 * Sets the alarm again after something that drops it or moves its time of day: a
 * restart, an app update, a new time zone, a changed clock.
 *
 * LOCKED_BOOT_COMPLETED is left out on purpose. The settings are encrypted with a key
 * that isn't available before the first unlock.
 */
@AndroidEntryPoint
class BootCompletedReceiver : BroadcastReceiver() {

    @Inject lateinit var reminderScheduler: ReminderScheduler
    @Inject lateinit var syncService: SyncService
    @Inject @ApplicationScope lateinit var scope: CoroutineScope

    override fun onReceive(context: Context, intent: Intent) = handle(intent)

    internal fun handle(intent: Intent) {
        if (intent.action !in ACTIONS) return
        // The server sends its daily summary by the account's time zone.
        if (intent.action == Intent.ACTION_TIMEZONE_CHANGED) syncService.onLocalChange()
        runAsync(scope, "BootCompletedReceiver") { reminderScheduler.reschedule() }
    }

    companion object {
        val ACTIONS = setOf(
            Intent.ACTION_BOOT_COMPLETED,
            Intent.ACTION_MY_PACKAGE_REPLACED,
            Intent.ACTION_TIMEZONE_CHANGED,
            Intent.ACTION_TIME_CHANGED
        )
    }
}
