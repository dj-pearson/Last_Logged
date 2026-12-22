package com.pearsonmedia.lastlogged.ui.components

import android.content.Context
import com.pearsonmedia.lastlogged.R
import com.pearsonmedia.lastlogged.data.local.entity.CompletionLog
import com.pearsonmedia.lastlogged.data.repository.TrackerRepository
import com.pearsonmedia.lastlogged.service.SuccessSoundService
import com.pearsonmedia.lastlogged.util.AppLog
import com.pearsonmedia.lastlogged.util.InputSanitizer
import dagger.hilt.android.qualifiers.ApplicationContext
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import javax.inject.Inject

/** Writes a completion and offers to take it back, the same way on every screen. */
class LogRecorder @Inject constructor(
    private val repository: TrackerRepository,
    private val successSoundService: SuccessSoundService,
    @ApplicationContext private val context: Context
) {
    /** The log Undo would remove, for as long as Undo is offered. */
    private val _undoableLogId = MutableStateFlow<String?>(null)
    val undoableLogId: StateFlow<String?> = _undoableLogId.asStateFlow()

    private val _error = MutableStateFlow<String?>(null)
    val error: StateFlow<String?> = _error.asStateFlow()

    /** Returns null, with [error] set, if nothing was saved. No [completedAt] means now. */
    suspend fun log(trackerId: String, completedAt: Long? = null, notes: String? = null): CompletionLog? {
        val cleanNotes = notes?.let(InputSanitizer::sanitizeNotes)?.ifEmpty { null }
        val log = attempt(R.string.error_log_failed) {
            if (completedAt == null) repository.logCompletion(trackerId, cleanNotes)
            else repository.logCompletionAt(trackerId, completedAt, cleanNotes)
        } ?: return null
        _undoableLogId.value = log.id
        successSoundService.playIfEnabled()
        return log
    }

    suspend fun expireUndo(logId: String) {
        delay(UNDO_MS)
        _undoableLogId.compareAndSet(logId, null)
    }

    suspend fun undo() {
        val logId = _undoableLogId.value ?: return
        // Cleared first, so a second tap does nothing.
        _undoableLogId.value = null
        attempt(R.string.error_undo_failed) { repository.deleteLog(logId) }
    }

    suspend fun <T> attempt(message: Int, action: suspend () -> T): T? = try {
        action()
    } catch (e: CancellationException) {
        throw e
    } catch (e: Exception) {
        AppLog.w("LogRecorder", "Couldn't save a change", e)
        _error.value = context.getString(message)
        null
    }

    fun dismissError() {
        _error.value = null
    }

    companion object {
        const val UNDO_MS = 4_000L
    }
}
