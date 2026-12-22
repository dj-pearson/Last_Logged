package com.pearsonmedia.lastlogged.ui.home

import androidx.lifecycle.SavedStateHandle
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.pearsonmedia.lastlogged.data.local.entity.TrackerCategory
import com.pearsonmedia.lastlogged.data.repository.TrackerLimitException
import com.pearsonmedia.lastlogged.data.repository.TrackerRepository
import com.pearsonmedia.lastlogged.service.ErrorReporter
import com.pearsonmedia.lastlogged.util.AppLog
import com.pearsonmedia.lastlogged.util.InputSanitizer
import dagger.hilt.android.lifecycle.HiltViewModel
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.launch
import javax.inject.Inject

enum class SaveState { EDITING, SAVING, SAVED, LIMIT_REACHED, FAILED }

@HiltViewModel
class AddTrackerViewModel @Inject constructor(
    private val savedState: SavedStateHandle,
    private val repository: TrackerRepository,
    private val errors: ErrorReporter
) : ViewModel() {

    /** The tracker being edited, or null for a new one. */
    private val trackerId: String? = savedState["trackerId"]
    val isEditing: Boolean = trackerId != null

    val categories: StateFlow<List<TrackerCategory>> = repository.getAllCategories()
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5000), emptyList())

    /** Null while it loads. Kept in the saved state, so it's still there after the process was killed. */
    val form: StateFlow<TrackerForm?> = savedState.getStateFlow(KEY_FORM, null)

    private val _isMissing = MutableStateFlow(false)

    /** The tracker was deleted, here or on another device, before the form opened. */
    val isMissing: StateFlow<Boolean> = _isMissing.asStateFlow()

    private val _saveState = MutableStateFlow(SaveState.EDITING)
    val saveState: StateFlow<SaveState> = _saveState.asStateFlow()

    init {
        if (form.value == null) viewModelScope.launch { load() }
    }

    private suspend fun load() {
        val loaded = if (trackerId == null) {
            // Every tracker has a category, so a new one starts in the first.
            // Another device may have cleared them all.
            if (repository.getAllCategories().first().isEmpty()) repository.seedDefaultCategories()
            TrackerForm(categoryId = repository.getAllCategories().first().firstOrNull()?.id)
        } else {
            repository.getItemById(trackerId)?.let(TrackerForm::of)
        }
        if (loaded == null) {
            _isMissing.value = true
            return
        }
        savedState[KEY_ORIGINAL] = loaded
        savedState[KEY_FORM] = loaded
    }

    fun update(change: (TrackerForm) -> TrackerForm) {
        form.value?.let { savedState[KEY_FORM] = change(it) }
        if (_saveState.value == SaveState.FAILED) _saveState.value = SaveState.EDITING
    }

    val hasChanges: Boolean get() = form.value != savedState.get<TrackerForm>(KEY_ORIGINAL)

    /** Ends in [saveState]. */
    fun save() {
        val form = form.value ?: return
        if (!form.isValid || _saveState.value == SaveState.SAVING || _saveState.value == SaveState.SAVED) return
        _saveState.value = SaveState.SAVING
        val name = InputSanitizer.sanitizeTrackerName(form.name)
        val days = form.intervalDays.takeIf { form.remind }
        viewModelScope.launch {
            _saveState.value = try {
                if (trackerId == null) {
                    repository.createItem(name, form.categoryId, days, form.iconName)
                } else {
                    repository.getItemById(trackerId)?.let {
                        repository.updateItem(
                            it.copy(
                                name = name,
                                categoryId = form.categoryId,
                                reminderIntervalDays = days,
                                iconName = form.iconName
                            )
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
                errors.capture(e, "database")
                SaveState.FAILED
            }
        }
    }

    /** The form is still there when the user comes back from the plans. */
    fun onLimitShown() {
        _saveState.value = SaveState.EDITING
    }

    private companion object {
        const val KEY_FORM = "form"
        const val KEY_ORIGINAL = "original"
    }
}
