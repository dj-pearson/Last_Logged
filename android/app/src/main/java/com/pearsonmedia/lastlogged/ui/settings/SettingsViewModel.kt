package com.pearsonmedia.lastlogged.ui.settings

import android.content.Context
import android.net.Uri
import androidx.core.content.FileProvider
import androidx.core.content.pm.PackageInfoCompat
import androidx.fragment.app.FragmentActivity
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.pearsonmedia.lastlogged.R
import com.pearsonmedia.lastlogged.data.repository.ImportReport
import com.pearsonmedia.lastlogged.data.repository.TrackerRepository
import com.pearsonmedia.lastlogged.service.AccountService
import com.pearsonmedia.lastlogged.service.AuthenticationResult
import com.pearsonmedia.lastlogged.service.BiometricService
import com.pearsonmedia.lastlogged.service.DeleteAccountResult
import com.pearsonmedia.lastlogged.service.ErrorReporter
import com.pearsonmedia.lastlogged.service.FreeTierLimits
import com.pearsonmedia.lastlogged.service.NotificationService
import com.pearsonmedia.lastlogged.service.ReminderScheduler
import com.pearsonmedia.lastlogged.service.RevenueCatService
import com.pearsonmedia.lastlogged.service.SecureStorageService
import com.pearsonmedia.lastlogged.service.SignOutResult
import com.pearsonmedia.lastlogged.service.SubscriptionStore
import com.pearsonmedia.lastlogged.service.SubscriptionTier
import com.pearsonmedia.lastlogged.service.SupabaseService
import com.pearsonmedia.lastlogged.service.SyncService
import com.pearsonmedia.lastlogged.service.SyncUiState
import com.pearsonmedia.lastlogged.ui.components.CancellationStats
import com.pearsonmedia.lastlogged.util.AppLog
import com.pearsonmedia.lastlogged.util.DataExporter
import com.pearsonmedia.lastlogged.util.ExportDocument
import dagger.hilt.android.lifecycle.HiltViewModel
import dagger.hilt.android.qualifiers.ApplicationContext
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import javax.inject.Inject

data class SettingsUiState(
    val isSignedIn: Boolean = false,
    val userEmail: String? = null,
    val subscriptionTier: SubscriptionTier = SubscriptionTier.FREE,
    val subscriptionStore: SubscriptionStore = SubscriptionStore.GOOGLE_PLAY,
    val sync: SyncUiState = SyncUiState(),
    val signOutPrompt: SignOutPrompt? = null,
    val isSigningOut: Boolean = false,
    val remindersEnabled: Boolean = true,
    val defaultReminderHour: Int = 9,
    val defaultReminderMinute: Int = 0,
    val biometricLockEnabled: Boolean = false,
    val biometricAvailable: Boolean = false,
    val biometricError: String? = null,
    /** Reminders are on here but Android won't show them. */
    val notificationsBlocked: Boolean = false,
    val cancellation: CancellationStats? = null,
    val successSoundEnabled: Boolean = false,
    val shareUsageStatistics: Boolean = true,
    val appVersion: String = "",
    val appBuildNumber: Int = 0,
    val isExporting: Boolean = false,
    /** Set when an export file is ready; the screen consumes it to open the share sheet. */
    val exportedFileUri: Uri? = null,
    val isImporting: Boolean = false,
    /** Set while the user is asked whether to add a file's contents. */
    val importPrompt: ImportPrompt? = null,
    /** Good news to show once, such as what an import added. */
    val notice: String? = null,
    val isClearing: Boolean = false,
    /** Set while the user is asked whether to clear everything. */
    val clearPrompt: ClearPrompt? = null,
    val wallpaperColors: Boolean = false,
    val isDeletingAccount: Boolean = false,
    val error: String? = null,
    val showDeleteConfirmation: Boolean = false,
    val deleteConfirmText: String = "",
    val deleteError: String? = null,
    /** The screen leaves for onboarding once this is set. */
    val accountDeleted: Boolean = false
) {
    val isPremium: Boolean get() = subscriptionTier != SubscriptionTier.FREE

    /** False only when we know the subscription was bought somewhere else. */
    val canManageInGooglePlay: Boolean
        get() = subscriptionTier != SubscriptionTier.PREMIUM || subscriptionStore == SubscriptionStore.GOOGLE_PLAY
}

@HiltViewModel
class SettingsViewModel @Inject constructor(
    private val repository: TrackerRepository,
    private val supabaseService: SupabaseService,
    private val accountService: AccountService,
    private val syncService: SyncService,
    private val revenueCatService: RevenueCatService,
    private val secureStorageService: SecureStorageService,
    private val biometricService: BiometricService,
    private val reminderScheduler: ReminderScheduler,
    private val notificationService: NotificationService,
    private val errors: ErrorReporter,
    @ApplicationContext private val context: Context
) : ViewModel() {

    private val _uiState = MutableStateFlow(SettingsUiState())
    val uiState: StateFlow<SettingsUiState> = _uiState.asStateFlow()

    init {
        loadSettings()
        observeAuthState()
        viewModelScope.launch {
            revenueCatService.tier.collect { _uiState.value = _uiState.value.copy(subscriptionTier = it) }
        }
        viewModelScope.launch {
            revenueCatService.store.collect { _uiState.value = _uiState.value.copy(subscriptionStore = it) }
        }
        viewModelScope.launch {
            biometricService.isEnabled.collect { _uiState.value = _uiState.value.copy(biometricLockEnabled = it) }
        }
        viewModelScope.launch {
            secureStorageService.wallpaperColors.collect { _uiState.value = _uiState.value.copy(wallpaperColors = it) }
        }
        viewModelScope.launch {
            syncService.uiState.collect { _uiState.value = _uiState.value.copy(sync = it) }
        }
    }

    private fun loadSettings() {
        try {
            val packageInfo = context.packageManager.getPackageInfo(context.packageName, 0)
            _uiState.value = _uiState.value.copy(
                appVersion = packageInfo.versionName ?: "1.0.0",
                appBuildNumber = PackageInfoCompat.getLongVersionCode(packageInfo).toInt(),
                remindersEnabled = secureStorageService.getRemindersEnabled(),
                defaultReminderHour = secureStorageService.getDefaultReminderHour(),
                defaultReminderMinute = secureStorageService.getDefaultReminderMinute(),
                successSoundEnabled = secureStorageService.getSuccessSoundEnabled(),
                shareUsageStatistics = secureStorageService.getShareUsageStatistics()
            )
        } catch (_: Exception) { }
    }

    /** Things the user can change in Android's own settings and come back from. */
    fun onResume() {
        _uiState.value = _uiState.value.copy(
            biometricAvailable = biometricService.isAvailable,
            notificationsBlocked = _uiState.value.remindersEnabled && !notificationService.canNotify()
        )
    }

    private fun observeAuthState() {
        viewModelScope.launch {
            combine(supabaseService.isSignedIn, supabaseService.currentUserEmail, ::Pair)
                .collect { (signedIn, email) ->
                    _uiState.value = _uiState.value.copy(isSignedIn = signedIn, userEmail = email)
                }
        }
    }

    fun toggleReminders(enabled: Boolean) {
        secureStorageService.setRemindersEnabled(enabled)
        _uiState.value = _uiState.value.copy(
            remindersEnabled = enabled,
            notificationsBlocked = enabled && !notificationService.canNotify()
        )
        reminderSettingsChanged()
    }

    /** This phone's alarm and the server's daily summary both follow these settings. */
    private fun reminderSettingsChanged() {
        reminderScheduler.requestReschedule()
        syncService.onLocalChange()
    }

    fun setDefaultReminderTime(hour: Int, minute: Int) {
        secureStorageService.setDefaultReminderHour(hour)
        secureStorageService.setDefaultReminderMinute(minute)
        _uiState.value = _uiState.value.copy(
            defaultReminderHour = hour,
            defaultReminderMinute = minute
        )
        reminderSettingsChanged()
    }

    /** The switch moves only once the user has proved who they are. */
    fun toggleBiometricLock(activity: FragmentActivity, enabled: Boolean) {
        _uiState.value = _uiState.value.copy(biometricError = null)
        biometricService.setEnabled(activity, enabled) { result ->
            _uiState.value = _uiState.value.copy(
                biometricError = when (result) {
                    is AuthenticationResult.Failed -> result.message
                    AuthenticationResult.NothingEnrolled -> context.getString(R.string.lock_nothing_enrolled)
                    else -> null
                }
            )
        }
    }

    fun explainCancellation() {
        viewModelScope.launch {
            _uiState.value = _uiState.value.copy(
                cancellation = CancellationStats(
                    activeTrackers = repository.getActiveItemCount(),
                    hiddenEntries = repository.countLogsBeyond(FreeTierLimits.MAX_HISTORY_PER_ITEM)
                )
            )
        }
    }

    fun closeCancellation() {
        _uiState.value = _uiState.value.copy(cancellation = null)
    }

    fun toggleSuccessSound(enabled: Boolean) {
        secureStorageService.setSuccessSoundEnabled(enabled)
        _uiState.value = _uiState.value.copy(successSoundEnabled = enabled)
    }

    fun toggleUsageStatistics(enabled: Boolean) {
        secureStorageService.setShareUsageStatistics(enabled)
        _uiState.value = _uiState.value.copy(shareUsageStatistics = enabled)
    }

    /**
     * Writes every local tracker, category, and completion log to a JSON file in
     * the app cache and hands it to the system share sheet.
     *
     * Emits [SettingsUiState.exportedFileUri] rather than launching the chooser
     * itself — starting an Activity needs a UI context, which the ViewModel
     * should not hold.
     */
    fun exportData() {
        viewModelScope.launch {
            _uiState.value = _uiState.value.copy(isExporting = true, error = null)
            try {
                val uri = withContext(Dispatchers.IO) {
                    val (categories, items, logs) = repository.exportSnapshot()
                    val json = DataExporter.buildExportJson(categories, items, logs)

                    val exportDir = DataExporter.directory(context).apply { mkdirs() }
                    // Only the newest export is kept; stale copies of a user's
                    // full history should not linger in the cache.
                    exportDir.listFiles()?.forEach { it.delete() }

                    val file = File(exportDir, DataExporter.fileName())
                    file.writeText(json)

                    FileProvider.getUriForFile(
                        context,
                        "${context.packageName}.fileprovider",
                        file
                    )
                }

                _uiState.value = _uiState.value.copy(
                    isExporting = false,
                    exportedFileUri = uri
                )
            } catch (e: Exception) {
                AppLog.w("SettingsViewModel", "Data action failed", e)
                errors.capture(e, "database")
                _uiState.value = _uiState.value.copy(
                    isExporting = false,
                    error = context.getString(R.string.error_export_failed)
                )
            }
        }
    }

    /** Call once the share sheet has been launched so it is not shown twice. */
    fun clearExportedFile() {
        _uiState.value = _uiState.value.copy(exportedFileUri = null)
    }

    /** Reads the chosen file and asks before adding anything. Null means the picker was closed. */
    fun openImport(uri: Uri?) {
        if (uri == null || _uiState.value.isImporting) return
        viewModelScope.launch {
            _uiState.value = _uiState.value.copy(isImporting = true, error = null, notice = null)
            _uiState.value = try {
                val document = withContext(Dispatchers.IO) { ExportDocument.read(readText(uri)) }
                _uiState.value.copy(
                    isImporting = false,
                    importPrompt = ImportPrompt(document, document.trackerItems.size, document.completionLogs.size)
                )
            } catch (e: ExportDocument.ReadException) {
                val message = when (e.problem) {
                    ExportDocument.Problem.NOT_AN_EXPORT -> R.string.error_import_not_export
                    ExportDocument.Problem.NEWER_VERSION -> R.string.error_import_newer
                }
                _uiState.value.copy(isImporting = false, error = context.getString(message))
            } catch (e: IOException) {
                unreadable(e)
            } catch (e: SecurityException) {
                unreadable(e)
            }
        }
    }

    private fun unreadable(e: Exception): SettingsUiState {
        AppLog.w("SettingsViewModel", "Import file couldn't be opened", e)
        return _uiState.value.copy(isImporting = false, error = context.getString(R.string.error_import_unreadable))
    }

    private fun readText(uri: Uri): String {
        val stream = context.contentResolver.openInputStream(uri) ?: throw IOException("No content")
        val bytes = stream.use { input ->
            val output = ByteArrayOutputStream()
            val buffer = ByteArray(64 * 1024)
            while (true) {
                val count = input.read(buffer)
                if (count < 0) break
                output.write(buffer, 0, count)
                // Far beyond any real history. A video picked by mistake shouldn't fill the memory.
                if (output.size() > MAX_IMPORT_BYTES) {
                    throw ExportDocument.ReadException(ExportDocument.Problem.NOT_AN_EXPORT)
                }
            }
            output.toByteArray()
        }
        return bytes.toString(Charsets.UTF_8)
    }

    /** The phone has no app that can pick a file. */
    fun importUnavailable() {
        _uiState.value = _uiState.value.copy(error = context.getString(R.string.error_import_no_picker))
    }

    fun dismissImport() {
        _uiState.value = _uiState.value.copy(importPrompt = null)
    }

    fun confirmImport() {
        val prompt = _uiState.value.importPrompt ?: return
        viewModelScope.launch {
            _uiState.value = _uiState.value.copy(isImporting = true, importPrompt = null)
            _uiState.value = try {
                val report = repository.importData(prompt.document)
                _uiState.value.copy(isImporting = false, notice = describe(report))
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                AppLog.w("SettingsViewModel", "Data action failed", e)
                errors.capture(e, "database")
                _uiState.value.copy(isImporting = false, error = context.getString(R.string.error_import_failed))
            }
        }
    }

    private fun describe(report: ImportReport): String {
        if (report.trackers + report.logs == 0) return context.getString(R.string.import_nothing_new)
        val resources = context.resources
        val added = context.getString(
            R.string.import_done,
            resources.getQuantityString(R.plurals.tracker_count, report.trackers, report.trackers),
            resources.getQuantityString(R.plurals.entry_count, report.logs, report.logs)
        )
        if (report.archivedForRoom == 0) return added
        val count = report.archivedForRoom
        return added + " " + resources.getQuantityString(R.plurals.import_archived_for_room, count, count)
    }

    fun dismissNotice() {
        _uiState.value = _uiState.value.copy(notice = null)
    }

    fun toggleWallpaperColors(enabled: Boolean) = secureStorageService.setWallpaperColors(enabled)

    /** Counts first, so the question can say what would go. */
    fun askToClear() {
        viewModelScope.launch {
            val (_, items, logs) = repository.exportSnapshot()
            // After a session expires the deletions still wait for the next sign-in.
            val syncs = _uiState.value.isSignedIn || _uiState.value.sync.sessionExpired
            _uiState.value = _uiState.value.copy(
                clearPrompt = ClearPrompt(items.size, logs.size, syncs = syncs)
            )
        }
    }

    fun dismissClear() {
        _uiState.value = _uiState.value.copy(clearPrompt = null)
    }

    /**
     * Only rows that are here can be deleted. An account this phone has never read would
     * come back whole at the first sync, so it's read first.
     */
    fun clearAllData() {
        if (_uiState.value.isClearing) return
        viewModelScope.launch {
            _uiState.value = _uiState.value.copy(isClearing = true, clearPrompt = null)
            try {
                if (!syncService.hasReadAccount()) {
                    _uiState.value = _uiState.value.copy(
                        isClearing = false,
                        error = context.getString(R.string.error_clear_data_unsynced)
                    )
                    return@launch
                }
                repository.clearAllData()
                _uiState.value = _uiState.value.copy(isClearing = false)
            } catch (e: Exception) {
                AppLog.w("SettingsViewModel", "Data action failed", e)
                errors.capture(e, "database")
                _uiState.value = _uiState.value.copy(
                    isClearing = false,
                    error = context.getString(R.string.error_clear_data_failed)
                )
            }
        }
    }

    fun showDeleteConfirmation() {
        _uiState.value = _uiState.value.copy(showDeleteConfirmation = true, deleteConfirmText = "", deleteError = null)
    }

    fun hideDeleteConfirmation() {
        _uiState.value = _uiState.value.copy(showDeleteConfirmation = false, deleteConfirmText = "", deleteError = null)
    }

    fun updateDeleteConfirmText(text: String) {
        _uiState.value = _uiState.value.copy(deleteConfirmText = text)
    }

    /** Local data goes only after the server says the account is gone. */
    fun deleteAccount() {
        val state = _uiState.value
        if (state.deleteConfirmText.trim() != DELETE_CONFIRMATION || state.isDeletingAccount) return
        viewModelScope.launch {
            _uiState.value = _uiState.value.copy(isDeletingAccount = true, deleteError = null)
            val message = when (accountService.deleteAccount()) {
                DeleteAccountResult.DELETED -> {
                    _uiState.value = _uiState.value.copy(
                        isDeletingAccount = false,
                        showDeleteConfirmation = false,
                        accountDeleted = true
                    )
                    return@launch
                }
                DeleteAccountResult.NOT_CONFIGURED -> R.string.delete_error_not_available
                DeleteAccountResult.UNAUTHORIZED -> R.string.delete_error_session
                DeleteAccountResult.SERVER_ERROR -> R.string.delete_error_server
                DeleteAccountResult.NO_RESPONSE -> R.string.delete_error_no_response
            }
            _uiState.value = _uiState.value.copy(
                isDeletingAccount = false,
                deleteError = context.getString(message)
            )
        }
    }

    fun retrySync() {
        viewModelScope.launch { syncService.retry() }
    }

    fun askToSignOut() {
        _uiState.value = _uiState.value.copy(signOutPrompt = SignOutPrompt.Confirm)
    }

    fun dismissSignOut() {
        _uiState.value = _uiState.value.copy(signOutPrompt = null)
    }

    /** Confirms whichever prompt is showing. The second one gives up unsynced changes. */
    fun confirmSignOut() {
        val prompt = _uiState.value.signOutPrompt ?: return
        if (_uiState.value.isSigningOut) return
        viewModelScope.launch {
            _uiState.value = _uiState.value.copy(isSigningOut = true)
            val result = accountService.signOut(discardUnsynced = prompt is SignOutPrompt.LoseChanges)
            _uiState.value = _uiState.value.copy(
                isSigningOut = false,
                signOutPrompt = when (result) {
                    SignOutResult.SignedOut -> null
                    is SignOutResult.UnsyncedChanges -> SignOutPrompt.LoseChanges(result.count)
                }
            )
        }
    }

    fun dismissError() {
        _uiState.value = _uiState.value.copy(error = null)
    }

    private companion object {
        const val MAX_IMPORT_BYTES = 64 * 1024 * 1024
    }
}
