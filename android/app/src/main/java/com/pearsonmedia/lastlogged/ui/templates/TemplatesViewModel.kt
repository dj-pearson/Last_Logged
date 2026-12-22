package com.pearsonmedia.lastlogged.ui.templates

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.pearsonmedia.lastlogged.data.repository.TrackerLimitException
import com.pearsonmedia.lastlogged.ui.home.SaveState
import com.pearsonmedia.lastlogged.util.AppLog
import com.pearsonmedia.lastlogged.util.TemplateChoice
import dagger.hilt.android.lifecycle.HiltViewModel
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.launch
import javax.inject.Inject

@HiltViewModel
class TemplatesViewModel @Inject constructor(private val picker: TemplatePicker) : ViewModel() {

    val selected: StateFlow<Set<TemplateChoice>> = picker.selected
    val added: StateFlow<Set<TemplateChoice>> =
        picker.added.stateIn(viewModelScope, SharingStarted.WhileSubscribed(5000), emptySet())

    private val _saveState = MutableStateFlow(SaveState.EDITING)
    val saveState: StateFlow<SaveState> = _saveState.asStateFlow()

    fun toggle(choice: TemplateChoice) {
        viewModelScope.launch {
            if (!picker.toggle(choice)) _saveState.value = SaveState.LIMIT_REACHED
        }
    }

    fun add() {
        if (_saveState.value == SaveState.SAVING || _saveState.value == SaveState.SAVED) return
        _saveState.value = SaveState.SAVING
        viewModelScope.launch {
            _saveState.value = try {
                picker.addSelected()
                SaveState.SAVED
            } catch (e: CancellationException) {
                throw e
            } catch (e: TrackerLimitException) {
                SaveState.LIMIT_REACHED
            } catch (e: Exception) {
                AppLog.w("TemplatesViewModel", "Adding templates failed", e)
                SaveState.FAILED
            }
        }
    }

    fun onLimitShown() {
        _saveState.value = SaveState.EDITING
    }
}
