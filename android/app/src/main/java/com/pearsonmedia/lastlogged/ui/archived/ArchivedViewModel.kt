package com.pearsonmedia.lastlogged.ui.archived

import android.content.Context
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.pearsonmedia.lastlogged.R
import com.pearsonmedia.lastlogged.data.local.entity.TrackerCategory
import com.pearsonmedia.lastlogged.data.local.entity.TrackerItem
import com.pearsonmedia.lastlogged.data.repository.TrackerLimitException
import com.pearsonmedia.lastlogged.data.repository.TrackerRepository
import com.pearsonmedia.lastlogged.service.ErrorReporter
import com.pearsonmedia.lastlogged.util.AppLog
import dagger.hilt.android.lifecycle.HiltViewModel
import dagger.hilt.android.qualifiers.ApplicationContext
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.launch
import javax.inject.Inject

@HiltViewModel
class ArchivedViewModel @Inject constructor(
    private val repository: TrackerRepository,
    @ApplicationContext private val context: Context,
    private val errors: ErrorReporter
) : ViewModel() {

    /** Null while it loads. */
    val items: StateFlow<List<TrackerItem>?> = repository.getArchivedItems()
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5000), null)

    val categories: StateFlow<List<TrackerCategory>> = repository.getAllCategories()
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5000), emptyList())

    private val _limitReached = MutableStateFlow(false)

    /** The free plan has no room to restore into; the screen opens the plans. */
    val limitReached: StateFlow<Boolean> = _limitReached.asStateFlow()

    /** What just happened, or went wrong, for a snackbar. */
    private val _message = MutableStateFlow<String?>(null)
    val message: StateFlow<String?> = _message.asStateFlow()

    fun restore(item: TrackerItem) = act(R.string.error_restore_failed, R.string.tracker_restored, item) {
        repository.unarchiveItem(item.id)
    }

    fun delete(item: TrackerItem) = act(R.string.error_delete_tracker_failed, R.string.tracker_deleted, item) {
        repository.deleteItem(item.id)
    }

    private fun act(failure: Int, success: Int, item: TrackerItem, action: suspend () -> Unit) {
        viewModelScope.launch {
            try {
                action()
                _message.value = context.getString(success, item.name)
            } catch (e: CancellationException) {
                throw e
            } catch (e: TrackerLimitException) {
                _limitReached.value = true
            } catch (e: Exception) {
                AppLog.w("ArchivedViewModel", "Couldn't save a change", e)
                errors.capture(e, "database")
                _message.value = context.getString(failure)
            }
        }
    }

    fun onLimitShown() {
        _limitReached.value = false
    }

    fun onMessageShown() {
        _message.value = null
    }
}
