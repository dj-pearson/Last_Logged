package com.pearsonmedia.lastlogged.ui.home

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.pearsonmedia.lastlogged.R
import com.pearsonmedia.lastlogged.data.local.entity.TrackerCategory
import com.pearsonmedia.lastlogged.data.local.entity.TrackerItem
import com.pearsonmedia.lastlogged.data.repository.TrackerRepository
import com.pearsonmedia.lastlogged.data.repository.TrackerQuota
import com.pearsonmedia.lastlogged.service.NotificationService
import com.pearsonmedia.lastlogged.service.SyncService
import com.pearsonmedia.lastlogged.ui.components.LogRecorder
import com.pearsonmedia.lastlogged.util.StreakUtil
import dagger.hilt.android.lifecycle.HiltViewModel
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.launch
import javax.inject.Inject

data class MilestoneEvent(
    val trackerName: String,
    val milestone: Int,
    val label: String
)

@HiltViewModel
class HomeViewModel @Inject constructor(
    private val repository: TrackerRepository,
    private val syncService: SyncService,
    private val quota: TrackerQuota,
    private val notificationService: NotificationService,
    private val recorder: LogRecorder
) : ViewModel() {

    val undoableLogId: StateFlow<String?> = recorder.undoableLogId
    val error: StateFlow<String?> = recorder.error

    private val permissionAnswered = MutableStateFlow(false)

    private val _isRefreshing = MutableStateFlow(false)
    val isRefreshing: StateFlow<Boolean> = _isRefreshing.asStateFlow()

    /**
     * Fires exactly once per milestone hit (3, 7, 14, 30, 100 logs).
     * HomeScreen observes and shows a celebration overlay, then calls clearMilestone().
     */
    private val _milestoneEvent = MutableStateFlow<MilestoneEvent?>(null)
    val milestoneEvent: StateFlow<MilestoneEvent?> = _milestoneEvent.asStateFlow()

    val sessionExpired: StateFlow<Boolean> = syncService.uiState
        .map { it.sessionExpired }
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5000), false)

    fun clearMilestone() { _milestoneEvent.value = null }

    /** Null until the database has answered, so an empty list always means no trackers. */
    val trackerItems: StateFlow<List<TrackerItem>?> = repository.getActiveItems()
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5000), null)

    val categories: StateFlow<List<TrackerCategory>> = repository.getAllCategories()
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5000), emptyList())

    /** Whether to explain notifications now: there's a reminder, and nobody has asked yet. */
    val askForNotifications: StateFlow<Boolean> = combine(trackerItems, permissionAnswered) { items, answered ->
        !answered && items.orEmpty().any { it.reminderIntervalDays != null } &&
            notificationService.shouldAskForPermission()
    }.stateIn(viewModelScope, SharingStarted.WhileSubscribed(5000), false)

    fun onNotificationsAnswered() {
        notificationService.markPermissionAsked()
        permissionAnswered.value = true
    }

    /** False sends the user to the plans instead. The repository has the final say. */
    fun canAddTracker(): Boolean = quota.canCreateTracker(trackerItems.value.orEmpty().size)

    fun logCompletion(item: TrackerItem, completedAt: Long? = null, notes: String? = null) {
        viewModelScope.launch {
            val log = recorder.log(item.id, completedAt, notes) ?: return@launch
            StreakUtil.milestoneFor(repository.getLogCountForTracker(item.id))?.let { milestone ->
                _milestoneEvent.value = MilestoneEvent(
                    trackerName = item.name,
                    milestone = milestone,
                    label = StreakUtil.labelFor(milestone)
                )
            }
            recorder.expireUndo(log.id)
        }
    }

    fun undoLastLog() {
        viewModelScope.launch { recorder.undo() }
    }

    fun archiveItem(item: TrackerItem) {
        viewModelScope.launch { recorder.attempt(R.string.error_archive_failed) { repository.archiveItem(item.id) } }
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
}
