package com.pearsonmedia.lastlogged.ui.components

import android.content.Context
import com.pearsonmedia.lastlogged.R
import com.pearsonmedia.lastlogged.data.local.entity.CompletionLog
import com.pearsonmedia.lastlogged.data.repository.TrackerRepository
import com.pearsonmedia.lastlogged.service.ErrorReporter
import com.pearsonmedia.lastlogged.service.SuccessSoundService
import com.pearsonmedia.lastlogged.util.AppLog
import com.pearsonmedia.lastlogged.util.InputSanitizer
import com.pearsonmedia.lastlogged.util.StreakUtil
import dagger.hilt.android.qualifiers.ApplicationContext
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import java.util.UUID
import javax.inject.Inject

/** Something that was just done and can be taken back while its message is on screen. */
class UndoOffer internal constructor(
    val message: String,
    /** A completion was logged, which the phone also confirms with a buzz. */
    val isLog: Boolean,
    internal val takeBack: suspend () -> Unit
) {
    val id: String = UUID.randomUUID().toString()
}

/** Logs, deletes and archives with an offer to undo, the same way on every screen. */
class LogRecorder @Inject constructor(
    private val repository: TrackerRepository,
    private val successSoundService: SuccessSoundService,
    @ApplicationContext private val context: Context,
    private val errors: ErrorReporter
) {
    private val _undoOffer = MutableStateFlow<UndoOffer?>(null)
    val undoOffer: StateFlow<UndoOffer?> = _undoOffer.asStateFlow()

    private val _error = MutableStateFlow<String?>(null)
    val error: StateFlow<String?> = _error.asStateFlow()

    /** Returns null, with [error] set, if nothing was saved. No [completedAt] means now. */
    suspend fun log(trackerId: String, completedAt: Long? = null, notes: String? = null): CompletionLog? =
        attempt(R.string.error_log_failed) {
            val log = if (completedAt == null) repository.logCompletion(trackerId, clean(notes))
            else repository.logCompletionAt(trackerId, completedAt, clean(notes))
            val milestone = StreakUtil.milestoneFor(repository.getLogCountForTracker(trackerId))
            val message = if (milestone == null) context.getString(R.string.logged_message)
            else context.resources.getQuantityString(R.plurals.logged_milestone, milestone, milestone)
            offer(message, R.string.error_undo_failed, isLog = true) { repository.deleteLog(log.id) }
            successSoundService.playIfEnabled()
            log
        }

    suspend fun editLog(logId: String, completedAt: Long, notes: String?) = attempt(R.string.error_log_failed) {
        repository.updateLog(logId, completedAt, clean(notes))
    }

    suspend fun deleteLog(logId: String) = attempt(R.string.error_delete_entry_failed) {
        repository.deleteLog(logId)
        offer(context.getString(R.string.entry_deleted), R.string.error_undo_failed) { repository.restoreLog(logId) }
    }

    suspend fun archive(trackerId: String, name: String) = attempt(R.string.error_archive_failed) {
        repository.archiveItem(trackerId)
        offer(context.getString(R.string.tracker_archived, name), R.string.error_undo_failed) {
            repository.unarchiveItem(trackerId, isUndo = true)
        }
    }

    private fun clean(notes: String?) = notes?.let(InputSanitizer::sanitizeNotes)?.ifEmpty { null }

    private fun offer(message: String, failure: Int, isLog: Boolean = false, takeBack: suspend () -> Unit) {
        _undoOffer.value = UndoOffer(message, isLog) { attempt(failure, takeBack) }
    }

    /** Its message has left the screen. */
    fun expire(offer: UndoOffer) {
        _undoOffer.compareAndSet(offer, null)
    }

    suspend fun undo() {
        val offer = _undoOffer.value ?: return
        // Cleared first, so a second tap does nothing.
        _undoOffer.value = null
        offer.takeBack()
    }

    suspend fun <T> attempt(message: Int, action: suspend () -> T): T? = try {
        action()
    } catch (e: CancellationException) {
        throw e
    } catch (e: Exception) {
        AppLog.w("LogRecorder", "Couldn't save a change", e)
        errors.capture(e, "database")
        _error.value = context.getString(message)
        null
    }

    fun dismissError() {
        _error.value = null
    }
}
