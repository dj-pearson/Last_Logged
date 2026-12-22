package com.pearsonmedia.lastlogged.ui.onboarding

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.pearsonmedia.lastlogged.data.repository.TrackerQuota
import com.pearsonmedia.lastlogged.service.AnalyticsService
import com.pearsonmedia.lastlogged.service.FreeTierLimits
import com.pearsonmedia.lastlogged.service.NotificationService
import com.pearsonmedia.lastlogged.service.SecureStorageService
import com.pearsonmedia.lastlogged.ui.templates.TemplatePicker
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
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import javax.inject.Inject

enum class SetupState { CHOOSING, SAVING, DONE, FAILED }

@HiltViewModel
class OnboardingViewModel @Inject constructor(
    private val picker: TemplatePicker,
    quota: TrackerQuota,
    private val notificationService: NotificationService,
    private val secureStorageService: SecureStorageService,
    private val analyticsService: AnalyticsService
) : ViewModel() {

    val selected: StateFlow<Set<TemplateChoice>> = picker.selected
    val added: StateFlow<Set<TemplateChoice>> =
        picker.added.stateIn(viewModelScope, SharingStarted.WhileSubscribed(5000), emptySet())

    /** Someone setting up again after deleting an account may already have paid. */
    val hasLimit: Boolean = !quota.canCreateTracker(FreeTierLimits.MAX_TRACKERS)

    /** Fixed for the visit, so answering doesn't pull the page out from under the user. */
    val asksForNotifications: Boolean = notificationService.shouldAskForPermission()

    private val toggles = Mutex()
    private val _limitReached = MutableStateFlow(false)
    val limitReached: StateFlow<Boolean> = _limitReached.asStateFlow()

    private val _state = MutableStateFlow(SetupState.CHOOSING)
    val state: StateFlow<SetupState> = _state.asStateFlow()

    fun toggle(choice: TemplateChoice) {
        viewModelScope.launch {
            // One at a time, so an earlier tap can't take back what a later one reported.
            toggles.withLock {
                val fits = picker.toggle(choice)
                _limitReached.value = !fits
                // Once per category, when its first template is picked.
                val picked = picker.selected.value.count { it.category == choice.category }
                if (fits && choice in picker.selected.value && picked == 1) analyticsService.trackCategorySelected()
            }
        }
    }

    fun onNotificationsAnswered() = notificationService.markPermissionAsked()

    /**
     * Adds the chosen templates, then marks setup as done, then reports [SetupState.DONE]
     * so the screen can leave. If the app dies in between, setup starts over and adds
     * nothing twice.
     */
    fun finish() {
        if (_state.value == SetupState.SAVING || _state.value == SetupState.DONE) return
        _state.value = SetupState.SAVING
        viewModelScope.launch {
            _state.value = try {
                picker.addSelected()
                secureStorageService.setOnboardingCompleted(true)
                analyticsService.trackOnboardingCompleted()
                SetupState.DONE
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                AppLog.w("OnboardingViewModel", "Setup failed", e)
                SetupState.FAILED
            }
        }
    }
}
