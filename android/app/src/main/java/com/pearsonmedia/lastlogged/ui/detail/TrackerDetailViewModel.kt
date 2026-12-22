package com.pearsonmedia.lastlogged.ui.detail

import androidx.lifecycle.SavedStateHandle
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.pearsonmedia.lastlogged.data.local.entity.CompletionLog
import com.pearsonmedia.lastlogged.data.local.entity.TrackerCategory
import com.pearsonmedia.lastlogged.data.local.entity.TrackerItem
import com.pearsonmedia.lastlogged.data.repository.LogStats
import com.pearsonmedia.lastlogged.data.repository.TrackerRepository
import com.pearsonmedia.lastlogged.service.FreeTierLimits
import com.pearsonmedia.lastlogged.service.RevenueCatService
import com.pearsonmedia.lastlogged.ui.components.LogRecorder
import dagger.hilt.android.lifecycle.HiltViewModel
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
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
    val isPremium: Boolean = false
) {
    val isMissing: Boolean get() = !isLoading && item == null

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
    private val recorder: LogRecorder
) : ViewModel() {

    private val trackerId: String = checkNotNull(savedStateHandle["trackerId"])

    val undoableLogId: StateFlow<String?> = recorder.undoableLogId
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

    val uiState: StateFlow<DetailUiState> = combine(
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
    }.stateIn(viewModelScope, SharingStarted.WhileSubscribed(5000), DetailUiState())

    fun loadOlder() {
        val state = uiState.value
        if (state.hasOlder && state.logs.size >= pageEnd.value) pageEnd.value += PAGE_SIZE
    }

    fun log(completedAt: Long? = null, notes: String? = null) {
        viewModelScope.launch {
            recorder.log(trackerId, completedAt, notes)?.let { recorder.expireUndo(it.id) }
        }
    }

    fun undo() {
        viewModelScope.launch { recorder.undo() }
    }

    fun dismissError() = recorder.dismissError()

    companion object {
        const val PAGE_SIZE = 50
    }
}
