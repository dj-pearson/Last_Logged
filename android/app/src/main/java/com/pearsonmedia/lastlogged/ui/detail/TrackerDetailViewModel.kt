package com.pearsonmedia.lastlogged.ui.detail

import androidx.lifecycle.SavedStateHandle
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.pearsonmedia.lastlogged.R
import com.pearsonmedia.lastlogged.data.local.entity.CompletionLog
import com.pearsonmedia.lastlogged.data.local.entity.TrackerCategory
import com.pearsonmedia.lastlogged.data.local.entity.TrackerItem
import com.pearsonmedia.lastlogged.data.repository.LogStats
import com.pearsonmedia.lastlogged.data.repository.TrackerLimitException
import com.pearsonmedia.lastlogged.data.repository.TrackerRepository
import com.pearsonmedia.lastlogged.service.ErrorReporter
import com.pearsonmedia.lastlogged.service.FreeTierLimits
import com.pearsonmedia.lastlogged.service.RevenueCatService
import com.pearsonmedia.lastlogged.ui.components.LogRecorder
import com.pearsonmedia.lastlogged.ui.components.UndoOffer
import dagger.hilt.android.lifecycle.HiltViewModel
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.catch
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.flatMapLatest
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.launch
import javax.inject.Inject

data class DetailUiState(
    val isLoading: Boolean = true,
    /** Null once loaded means it was deleted, here or on another device. */
    val item: TrackerItem? = null,
    val category: TrackerCategory? = null,
    val logs: List<CompletionLog> = emptyList(),
    val stats: LogStats = LogStats(),
    val isPremium: Boolean = false,
    /** The database couldn't be read. */
    val failed: Boolean = false
) {
    val isMissing: Boolean get() = !isLoading && !failed && item == null

    /** Entries the free plan doesn't show. They're still counted in [stats]. */
    val hiddenEntries: Int get() = if (isPremium) 0 else (stats.total - FreeTierLimits.MAX_HISTORY_PER_ITEM).coerceAtLeast(0)

    val hasOlder: Boolean get() = isPremium && logs.size >= TrackerDetailViewModel.PAGE_SIZE && logs.size < stats.total
}

@OptIn(ExperimentalCoroutinesApi::class)
@HiltViewModel
class TrackerDetailViewModel @Inject constructor(
    savedStateHandle: SavedStateHandle,
    private val repository: TrackerRepository,
    revenueCatService: RevenueCatService,
    private val recorder: LogRecorder,
    private val errors: ErrorReporter
) : ViewModel() {

    private val trackerId: String = checkNotNull(savedStateHandle["trackerId"])

    val undoOffer: StateFlow<UndoOffer?> = recorder.undoOffer
    val error: StateFlow<String?> = recorder.error

    private val pageEnd = MutableStateFlow(PAGE_SIZE)

    private data class History(val logs: List<CompletionLog>, val isPremium: Boolean)

    private val history = combine(revenueCatService.isPremium, pageEnd, ::Pair)
        .distinctUntilChanged()
        .flatMapLatest { (premium, end) ->
            val limit = if (premium) end else FreeTierLimits.MAX_HISTORY_PER_ITEM
            repository.getLogsForTrackerLimited(trackerId, limit).map { History(it, premium) }
        }

    private val itemWithCategory = repository.observeItem(trackerId).map { item ->
        item to item?.categoryId?.let { repository.getCategoryById(it) }
    }

    private val attempt = MutableStateFlow(0)

    val uiState: StateFlow<DetailUiState> = attempt.flatMapLatest { read() }
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5000), DetailUiState())

    private fun read(): Flow<DetailUiState> = combine(
        itemWithCategory, history, repository.observeStats(trackerId)
    ) { (item, category), history, stats ->
        DetailUiState(
            isLoading = false,
            item = item,
            category = category,
            logs = history.logs,
            stats = stats,
            isPremium = history.isPremium
        )
    }.catch {
        errors.capture(it, "database")
        emit(DetailUiState(isLoading = false, failed = true))
    }

    fun retry() {
        attempt.value++
    }

    fun loadOlder() {
        val state = uiState.value
        if (state.hasOlder && state.logs.size >= pageEnd.value) pageEnd.value += PAGE_SIZE
    }

    fun log(completedAt: Long? = null, notes: String? = null) {
        viewModelScope.launch { recorder.log(trackerId, completedAt, notes) }
    }

    /** No [completedAt] keeps the time the entry has. */
    fun editEntry(log: CompletionLog, completedAt: Long?, notes: String?) {
        viewModelScope.launch { recorder.editLog(log.id, completedAt ?: log.completedAt, notes) }
    }

    fun deleteEntry(log: CompletionLog) {
        viewModelScope.launch { recorder.deleteLog(log.id) }
    }

    fun archive() {
        val item = uiState.value.item ?: return
        viewModelScope.launch { recorder.archive(item.id, item.name) }
    }

    private val _limitReached = MutableStateFlow(false)

    /** The free plan has no room to restore into; the screen opens the plans. */
    val limitReached: StateFlow<Boolean> = _limitReached.asStateFlow()

    fun restore() {
        viewModelScope.launch {
            recorder.attempt(R.string.error_restore_failed) {
                try {
                    repository.unarchiveItem(trackerId)
                } catch (e: TrackerLimitException) {
                    _limitReached.value = true
                }
            }
        }
    }

    fun onLimitShown() {
        _limitReached.value = false
    }

    fun undo() {
        viewModelScope.launch { recorder.undo() }
    }

    fun onUndoExpired(offer: UndoOffer) = recorder.expire(offer)

    fun dismissError() = recorder.dismissError()

    companion object {
        const val PAGE_SIZE = 50
    }
}
