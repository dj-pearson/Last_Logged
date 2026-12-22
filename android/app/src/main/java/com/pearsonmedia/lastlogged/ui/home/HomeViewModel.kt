package com.pearsonmedia.lastlogged.ui.home

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.pearsonmedia.lastlogged.R
import com.pearsonmedia.lastlogged.data.local.entity.TrackerCategory
import com.pearsonmedia.lastlogged.data.local.entity.TrackerItem
import com.pearsonmedia.lastlogged.data.repository.TrackerQuota
import com.pearsonmedia.lastlogged.data.repository.TrackerRepository
import com.pearsonmedia.lastlogged.service.ErrorReporter
import com.pearsonmedia.lastlogged.service.NotificationService
import com.pearsonmedia.lastlogged.service.SecureStorageService
import com.pearsonmedia.lastlogged.service.SyncService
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
import kotlinx.coroutines.flow.flatMapLatest
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.launch
import javax.inject.Inject

/** What there is to show. Loading and failing are never mistaken for having no trackers. */
sealed interface HomeData {
    data object Loading : HomeData
    data object Failed : HomeData
    data class Ready(val items: List<TrackerItem>, val categories: List<TrackerCategory>) : HomeData
}

@OptIn(ExperimentalCoroutinesApi::class)
@HiltViewModel
class HomeViewModel @Inject constructor(
    private val repository: TrackerRepository,
    private val syncService: SyncService,
    private val quota: TrackerQuota,
    private val notificationService: NotificationService,
    private val recorder: LogRecorder,
    private val storage: SecureStorageService,
    private val errors: ErrorReporter
) : ViewModel() {

    val undoOffer: StateFlow<UndoOffer?> = recorder.undoOffer
    val error: StateFlow<String?> = recorder.error

    private val permissionAnswered = MutableStateFlow(false)

    private val _isRefreshing = MutableStateFlow(false)
    val isRefreshing: StateFlow<Boolean> = _isRefreshing.asStateFlow()

    val sessionExpired: StateFlow<Boolean> = syncService.uiState
        .map { it.sessionExpired }
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5000), false)

    private val attempt = MutableStateFlow(0)

    val data: StateFlow<HomeData> = attempt.flatMapLatest { read() }
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5000), HomeData.Loading)

    private fun read(): Flow<HomeData> =
        combine(repository.getActiveItems(), repository.getAllCategories()) { items, categories ->
            HomeData.Ready(items, categories) as HomeData
        }.catch {
            errors.capture(it, "database")
            emit(HomeData.Failed)
        }

    fun retry() {
        attempt.value++
    }

    private val _view = MutableStateFlow(loadView())
    val view: StateFlow<HomeView> = _view.asStateFlow()

    private fun loadView() = HomeView(
        sort = HomeSort.entries.firstOrNull { it.name == storage.getString(KEY_SORT) } ?: HomeSort.MOST_OVERDUE,
        overdueOnly = storage.getBoolean(KEY_OVERDUE_ONLY),
        categoryId = storage.getString(KEY_CATEGORY)?.ifEmpty { null }
    )

    fun setView(view: HomeView) {
        _view.value = view
        storage.setString(KEY_SORT, view.sort.name)
        storage.setBoolean(KEY_OVERDUE_ONLY, view.overdueOnly)
        storage.setString(KEY_CATEGORY, view.categoryId.orEmpty())
    }

    /** From the reminder summary: what's due, whatever was filtered before. */
    fun showOverdue() = setView(_view.value.copy(overdueOnly = true, categoryId = null))

    /** Whether to explain notifications now: there's a reminder, and nobody has asked yet. */
    val askForNotifications: StateFlow<Boolean> = combine(data, permissionAnswered) { data, answered ->
        !answered && data is HomeData.Ready && data.items.any { it.reminderIntervalDays != null } &&
            notificationService.shouldAskForPermission()
    }.stateIn(viewModelScope, SharingStarted.WhileSubscribed(5000), false)

    fun onNotificationsAnswered() {
        notificationService.markPermissionAsked()
        permissionAnswered.value = true
    }

    /** False sends the user to the plans instead. The repository has the final say. */
    fun canAddTracker(): Boolean =
        quota.canCreateTracker((data.value as? HomeData.Ready)?.items.orEmpty().size)

    fun logCompletion(item: TrackerItem, completedAt: Long? = null, notes: String? = null) {
        viewModelScope.launch { recorder.log(item.id, completedAt, notes) }
    }

    fun undo() {
        viewModelScope.launch { recorder.undo() }
    }

    fun onUndoExpired(offer: UndoOffer) = recorder.expire(offer)

    fun archiveItem(item: TrackerItem) {
        viewModelScope.launch { recorder.archive(item.id, item.name) }
    }

    /** Moves a tracker [by] places within its category in the custom order. */
    fun move(item: TrackerItem, by: Int) {
        val ready = data.value as? HomeData.Ready ?: return
        val order = HomeList.moved(ready.items, ready.categories, item.id, by) ?: return
        viewModelScope.launch { recorder.attempt(R.string.error_save_failed) { repository.reorderItems(order) } }
    }

    fun dismissError() = recorder.dismissError()

    /** Pull-to-refresh: spins until the pass ends. Problems show in Settings. */
    fun refresh() {
        if (_isRefreshing.value) return
        viewModelScope.launch {
            _isRefreshing.value = true
            try {
                syncService.syncNow()
            } finally {
                _isRefreshing.value = false
            }
        }
    }

    private companion object {
        const val KEY_SORT = "home_sort"
        const val KEY_OVERDUE_ONLY = "home_overdue_only"
        const val KEY_CATEGORY = "home_category"
    }
}
