package com.pearsonmedia.lastlogged.ui.home

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.pearsonmedia.lastlogged.data.local.entity.TrackerCategory
import com.pearsonmedia.lastlogged.data.local.entity.TrackerItem
import com.pearsonmedia.lastlogged.data.repository.TrackerLimitException
import com.pearsonmedia.lastlogged.data.repository.TrackerRepository
import com.pearsonmedia.lastlogged.util.AppLog
import dagger.hilt.android.lifecycle.HiltViewModel
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.launch
import javax.inject.Inject

enum class SaveState { EDITING, SAVING, SAVED, LIMIT_REACHED, FAILED }

@HiltViewModel
class AddTrackerViewModel @Inject constructor(
    private val repository: TrackerRepository
) : ViewModel() {

    val categories: StateFlow<List<TrackerCategory>> = repository.getAllCategories()
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5000), emptyList())

    private val _saveState = MutableStateFlow(SaveState.EDITING)
    val saveState: StateFlow<SaveState> = _saveState.asStateFlow()

    suspend fun loadTracker(id: String): TrackerItem? = repository.getItemById(id)

    /** Creates a tracker, or changes the one called [editingId]. Ends in [saveState]. */
    fun save(editingId: String?, name: String, categoryId: String?, reminderDays: Int?) {
        if (_saveState.value == SaveState.SAVING || _saveState.value == SaveState.SAVED) return
        _saveState.value = SaveState.SAVING
        viewModelScope.launch {
            _saveState.value = try {
                if (editingId == null) {
                    repository.createItem(name, categoryId, reminderDays, iconName = "checklist")
                } else {
                    repository.getItemById(editingId)?.let {
                        repository.updateItem(
                            it.copy(name = name, categoryId = categoryId, reminderIntervalDays = reminderDays)
                        )
                    }
                }
                SaveState.SAVED
            } catch (e: CancellationException) {
                throw e
            } catch (e: TrackerLimitException) {
                SaveState.LIMIT_REACHED
            } catch (e: Exception) {
                AppLog.w("AddTrackerViewModel", "Save failed", e)
                SaveState.FAILED
            }
        }
    }

    /** The form is still there when the user comes back from the plans. */
    fun onLimitShown() {
        _saveState.value = SaveState.EDITING
    }
}
