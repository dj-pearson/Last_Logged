package com.pearsonmedia.lastlogged.service

import com.pearsonmedia.lastlogged.util.AppLog
import kotlinx.coroutines.CancellationException
import java.time.ZoneId
import javax.inject.Inject
import javax.inject.Singleton

/** Columns of `public.users` that steer the server's daily summary. */
data class ReminderProfile(
    /** An IANA name, or null when the phone has only an offset. The column is left alone then. */
    val timeZone: String?,
    val hour: Int,
    val isEnabled: Boolean
)

/** Tells the server about this phone's reminder settings. Runs with every sync. */
fun interface ProfileSender {
    suspend fun send(authId: String)

    companion object {
        val None = ProfileSender { }
    }
}

/**
 * Sends the reminder settings when they differ from what the server was last told. Going with
 * a sync, a change made offline is sent later like everything else, and a new time zone is
 * noticed even if nobody was told about it.
 */
@Singleton
class ReminderProfileService @Inject constructor(
    private val auth: AuthGateway,
    private val storage: SecureStorageService
) : ProfileSender {

    internal var zoneName: () -> String = { ZoneId.systemDefault().id }

    private fun current() = ReminderProfile(
        timeZone = zoneName().takeIf(::isIanaName),
        hour = storage.getDefaultReminderHour().coerceIn(0, 23),
        isEnabled = storage.getRemindersEnabled()
    )

    override suspend fun send(authId: String) {
        val profile = current()
        val mark = "$authId ${profile.timeZone} ${profile.hour} ${profile.isEnabled}"
        if (storage.getString(KEY_SENT) == mark) return
        try {
            auth.updateReminderProfile(authId, profile)
            storage.setString(KEY_SENT, mark)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            AppLog.w("ReminderProfile", "Reminder settings not sent yet, will try again", e)
        }
    }

    companion object {
        /** Which account was told what. Removed at sign-out. */
        const val KEY_SENT = "reminder_profile_sent"

        /** Offsets such as `GMT-06:00` are valid zones to Java and aren't in this list. */
        internal fun isIanaName(id: String) = id in ZoneId.getAvailableZoneIds() && !id.startsWith("systemv/", ignoreCase = true)
    }
}
