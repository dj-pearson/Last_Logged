package com.pearsonmedia.lastlogged.ui.settings

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.selection.toggleable
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.HelpOutline
import androidx.compose.material.icons.automirrored.filled.Logout
import androidx.compose.material.icons.automirrored.filled.VolumeUp
import androidx.compose.material.icons.filled.AccountCircle
import androidx.compose.material.icons.automirrored.filled.EventNote
import androidx.compose.material.icons.filled.AllInclusive
import androidx.compose.material.icons.filled.Archive
import androidx.compose.material.icons.filled.CreditCard
import androidx.compose.material.icons.filled.BarChart
import androidx.compose.material.icons.filled.Category
import androidx.compose.material.icons.filled.DeleteForever
import androidx.compose.material.icons.filled.DeleteSweep
import androidx.compose.material.icons.filled.Description
import androidx.compose.material.icons.filled.FileDownload
import androidx.compose.material.icons.filled.FileUpload
import androidx.compose.material.icons.filled.Info
import androidx.compose.material.icons.filled.Lock
import androidx.compose.material.icons.filled.MailOutline
import androidx.compose.material.icons.filled.NotificationsActive
import androidx.compose.material.icons.filled.NotificationsOff
import androidx.compose.material.icons.filled.Palette
import androidx.compose.material.icons.filled.PrivacyTip
import androidx.compose.material.icons.filled.Schedule
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material.icons.filled.Source
import androidx.compose.material.icons.filled.WorkspacePremium
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Switch
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import androidx.fragment.app.FragmentActivity
import androidx.hilt.navigation.compose.hiltViewModel
import androidx.lifecycle.compose.LifecycleResumeEffect
import com.pearsonmedia.lastlogged.R
import com.pearsonmedia.lastlogged.service.FreeTierLimits
import com.pearsonmedia.lastlogged.service.SubscriptionStore
import com.pearsonmedia.lastlogged.service.SubscriptionTier
import com.pearsonmedia.lastlogged.ui.components.AppScaffold
import com.pearsonmedia.lastlogged.ui.components.CancellationDialog
import com.pearsonmedia.lastlogged.ui.components.GroupRow
import com.pearsonmedia.lastlogged.ui.components.RowGroup
import com.pearsonmedia.lastlogged.ui.components.ScreenColumn
import com.pearsonmedia.lastlogged.ui.components.SectionTitle
import com.pearsonmedia.lastlogged.ui.components.ShowError
import com.pearsonmedia.lastlogged.ui.components.TimeDialog
import com.pearsonmedia.lastlogged.ui.components.findActivity
import com.pearsonmedia.lastlogged.ui.components.formatTime
import com.pearsonmedia.lastlogged.ui.components.openNotificationSettings
import com.pearsonmedia.lastlogged.util.UrlOpener
import kotlinx.coroutines.launch
import java.time.LocalTime

/** Where Settings can lead. */
class SettingsNavigation(
    val back: () -> Unit = {},
    val toAuth: () -> Unit = {},
    val toPaywall: () -> Unit = {},
    val toCategories: () -> Unit = {},
    val toArchived: () -> Unit = {},
    val toLicenses: () -> Unit = {},
    val afterAccountDeleted: () -> Unit = {}
)

@Composable
fun SettingsScreen(navigation: SettingsNavigation, viewModel: SettingsViewModel = hiltViewModel()) {
    val uiState by viewModel.uiState.collectAsState()
    val context = LocalContext.current
    val snackbar = remember { SnackbarHostState() }

    LaunchedEffect(uiState.accountDeleted) {
        if (uiState.accountDeleted) navigation.afterAccountDeleted()
    }
    LifecycleResumeEffect(Unit) {
        viewModel.onResume()
        onPauseOrDispose { }
    }
    ShareExport(uiState.exportedFileUri, onShared = viewModel::clearExportedFile)

    AppScaffold(
        title = stringResource(R.string.settings_title),
        onBack = navigation.back,
        snackbarHost = {
            ShowError(snackbar, uiState.error, viewModel::dismissError)
            ShowError(snackbar, uiState.notice, viewModel::dismissNotice)
            SnackbarHost(snackbar)
        }
    ) { padding ->
        ScreenColumn(padding) {
            AccountSection(uiState, viewModel, navigation)
            PlanSection(uiState, viewModel, navigation)
            SectionTitle(stringResource(R.string.trackers_section))
            RowGroup {
                GroupRow(
                    stringResource(R.string.categories_title),
                    icon = Icons.Default.Category,
                    onClick = navigation.toCategories
                )
                GroupRow(
                    stringResource(R.string.archived_title),
                    icon = Icons.Default.Archive,
                    onClick = navigation.toArchived
                )
            }
            RemindersSection(uiState, viewModel)
            AppSection(uiState, viewModel)
            DataSection(uiState, viewModel)
            HelpSection(uiState, navigation, snackbar)
            Spacer(Modifier.height(24.dp))
        }
    }
    SettingsDialogs(uiState, viewModel)
}

/** Opens the share sheet once the file is there. Starting an activity needs a UI context. */
@Composable
private fun ShareExport(uri: Uri?, onShared: () -> Unit) {
    val context = LocalContext.current
    val subject = stringResource(R.string.export_subject)
    val title = stringResource(R.string.export_share_title)
    LaunchedEffect(uri) {
        if (uri == null) return@LaunchedEffect
        val share = Intent(Intent.ACTION_SEND)
            .setType("application/json")
            .putExtra(Intent.EXTRA_STREAM, uri)
            .putExtra(Intent.EXTRA_SUBJECT, subject)
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        context.startActivity(Intent.createChooser(share, title))
        onShared()
    }
}

@Composable
private fun AccountSection(uiState: SettingsUiState, viewModel: SettingsViewModel, navigation: SettingsNavigation) {
    SectionTitle(stringResource(R.string.account_section))
    RowGroup {
        if (uiState.isSignedIn) {
            GroupRow(uiState.userEmail ?: stringResource(R.string.signed_in), icon = Icons.Default.AccountCircle)
            SyncStatusRow(sync = uiState.sync, onRetry = viewModel::retrySync)
            GroupRow(
                stringResource(R.string.sign_out),
                icon = Icons.AutoMirrored.Filled.Logout,
                onClick = viewModel::askToSignOut
            )
        } else {
            GroupRow(
                stringResource(R.string.sign_in),
                supporting = stringResource(
                    if (uiState.sync.sessionExpired) R.string.session_expired else R.string.sign_in_prompt
                ),
                icon = Icons.Default.AccountCircle,
                onClick = navigation.toAuth
            )
        }
    }
}

@Composable
private fun PlanSection(uiState: SettingsUiState, viewModel: SettingsViewModel, navigation: SettingsNavigation) {
    val context = LocalContext.current
    SectionTitle(stringResource(R.string.subscription_section))
    RowGroup {
        GroupRow(
            stringResource(
                when (uiState.subscriptionTier) {
                    SubscriptionTier.FREE -> R.string.plan_free
                    SubscriptionTier.PREMIUM -> R.string.plan_premium
                    SubscriptionTier.LIFETIME -> R.string.plan_lifetime_owned
                }
            ),
            supporting = if (uiState.isPremium) null else stringResource(
                R.string.plan_free_summary,
                pluralStringResource(
                    R.plurals.tracker_count, FreeTierLimits.MAX_TRACKERS, FreeTierLimits.MAX_TRACKERS
                )
            ),
            icon = Icons.Default.WorkspacePremium,
            iconTint = if (uiState.isPremium) MaterialTheme.colorScheme.primary
            else MaterialTheme.colorScheme.onSurfaceVariant
        )
        if (!uiState.isPremium) {
            GroupRow(
                stringResource(R.string.upgrade_to_premium),
                titleColor = MaterialTheme.colorScheme.primary,
                icon = Icons.Default.AllInclusive,
                iconTint = MaterialTheme.colorScheme.primary,
                onClick = navigation.toPaywall
            )
        }
        // A lifetime purchase has nothing to manage or cancel.
        if (uiState.subscriptionTier == SubscriptionTier.PREMIUM) {
            when (uiState.subscriptionStore) {
                SubscriptionStore.GOOGLE_PLAY -> GroupRow(
                    stringResource(R.string.manage_subscription),
                    supporting = stringResource(R.string.manage_subscription_hint),
                    icon = Icons.Default.CreditCard,
                    onClick = { UrlOpener.openSubscriptions(context) }
                )
                SubscriptionStore.APP_STORE -> GroupRow(
                    stringResource(R.string.managed_in_app_store),
                    supporting = stringResource(R.string.managed_in_app_store_hint),
                    icon = Icons.Default.CreditCard
                )
                SubscriptionStore.OTHER -> Unit
            }
            GroupRow(
                stringResource(R.string.cancellation_row),
                icon = Icons.AutoMirrored.Filled.EventNote,
                onClick = viewModel::explainCancellation
            )
        }
    }
}

@Composable
private fun RemindersSection(uiState: SettingsUiState, viewModel: SettingsViewModel) {
    val context = LocalContext.current
    var pickingTime by rememberSaveable { mutableStateOf(false) }
    val time = LocalTime.of(uiState.defaultReminderHour, uiState.defaultReminderMinute)

    SectionTitle(stringResource(R.string.notifications_section))
    RowGroup {
        if (uiState.notificationsBlocked) {
            GroupRow(
                stringResource(R.string.notifications_blocked_title),
                supporting = stringResource(R.string.notifications_blocked_body),
                icon = Icons.Default.NotificationsOff,
                iconTint = MaterialTheme.colorScheme.error,
                onClick = { openNotificationSettings(context) }
            )
        }
        SwitchRow(
            stringResource(R.string.enable_notifications),
            checked = uiState.remindersEnabled,
            onChange = viewModel::toggleReminders,
            icon = Icons.Default.NotificationsActive
        )
        if (uiState.remindersEnabled) {
            GroupRow(
                stringResource(R.string.reminder_time),
                supporting = formatTime(time),
                icon = Icons.Default.Schedule,
                onClick = { pickingTime = true }
            )
        }
        GroupRow(
            stringResource(R.string.notifications_system_settings),
            supporting = stringResource(R.string.notifications_system_settings_hint),
            icon = Icons.Default.Settings,
            onClick = { openNotificationSettings(context) }
        )
    }

    if (pickingTime) {
        TimeDialog(
            time = time,
            onDismiss = { pickingTime = false },
            onConfirm = {
                viewModel.setDefaultReminderTime(it.hour, it.minute)
                pickingTime = false
            }
        )
    }
}

@Composable
private fun AppSection(uiState: SettingsUiState, viewModel: SettingsViewModel) {
    val context = LocalContext.current
    SectionTitle(stringResource(R.string.app_section))
    RowGroup {
        SwitchRow(
            stringResource(R.string.biometric_lock),
            supporting = uiState.biometricError ?: stringResource(
                if (uiState.biometricAvailable) R.string.biometric_lock_description
                else R.string.lock_needs_screen_lock
            ),
            isError = uiState.biometricError != null,
            checked = uiState.biometricLockEnabled,
            enabled = uiState.biometricAvailable,
            onChange = { enabled ->
                (context.findActivity() as? FragmentActivity)?.let { viewModel.toggleBiometricLock(it, enabled) }
            },
            icon = Icons.Default.Lock
        )
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            SwitchRow(
                stringResource(R.string.wallpaper_colors),
                supporting = stringResource(R.string.wallpaper_colors_hint),
                checked = uiState.wallpaperColors,
                onChange = viewModel::toggleWallpaperColors,
                icon = Icons.Default.Palette
            )
        }
        SwitchRow(
            stringResource(R.string.success_sound),
            supporting = stringResource(R.string.success_sound_description),
            checked = uiState.successSoundEnabled,
            onChange = viewModel::toggleSuccessSound,
            icon = Icons.AutoMirrored.Filled.VolumeUp
        )
        SwitchRow(
            stringResource(R.string.usage_statistics),
            supporting = stringResource(R.string.usage_statistics_hint),
            checked = uiState.shareUsageStatistics,
            onChange = viewModel::toggleUsageStatistics,
            icon = Icons.Default.BarChart
        )
    }
}

@Composable
private fun DataSection(uiState: SettingsUiState, viewModel: SettingsViewModel) {
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument(), viewModel::openImport)
    SectionTitle(stringResource(R.string.data_section))
    RowGroup {
        GroupRow(
            stringResource(R.string.export_data),
            supporting = stringResource(R.string.export_hint),
            icon = Icons.Default.FileDownload,
            enabled = !uiState.isExporting,
            onClick = viewModel::exportData,
            trailing = { if (uiState.isExporting) Progress() }
        )
        GroupRow(
            stringResource(R.string.import_data),
            supporting = stringResource(R.string.import_hint),
            icon = Icons.Default.FileUpload,
            enabled = !uiState.isImporting,
            onClick = {
                try {
                    picker.launch(IMPORT_TYPES)
                } catch (e: ActivityNotFoundException) {
                    viewModel.importUnavailable()
                }
            },
            trailing = { if (uiState.isImporting) Progress() }
        )
        GroupRow(
            stringResource(R.string.clear_all_data),
            titleColor = MaterialTheme.colorScheme.error,
            iconTint = MaterialTheme.colorScheme.error,
            icon = Icons.Default.DeleteSweep,
            enabled = !uiState.isClearing,
            onClick = viewModel::askToClear,
            trailing = { if (uiState.isClearing) Progress() }
        )
        if (uiState.isSignedIn) {
            GroupRow(
                stringResource(R.string.delete_account),
                titleColor = MaterialTheme.colorScheme.error,
                iconTint = MaterialTheme.colorScheme.error,
                icon = Icons.Default.DeleteForever,
                onClick = viewModel::showDeleteConfirmation
            )
        }
    }
}

@Composable
private fun HelpSection(uiState: SettingsUiState, navigation: SettingsNavigation, snackbar: SnackbarHostState) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val version = stringResource(R.string.version_value, uiState.appVersion, uiState.appBuildNumber)
    val subject = stringResource(R.string.support_subject, version)
    val noMailApp = stringResource(R.string.no_mail_app, UrlOpener.SUPPORT_EMAIL)

    SectionTitle(stringResource(R.string.help_section))
    RowGroup {
        GroupRow(
            stringResource(R.string.support_site),
            icon = Icons.AutoMirrored.Filled.HelpOutline,
            onClick = { UrlOpener.openSupport(context) }
        )
        GroupRow(
            stringResource(R.string.contact_support),
            supporting = UrlOpener.SUPPORT_EMAIL,
            icon = Icons.Default.MailOutline,
            onClick = { if (!UrlOpener.emailSupport(context, subject)) scope.launch { snackbar.showSnackbar(noMailApp) } }
        )
        GroupRow(
            stringResource(R.string.terms_of_service),
            icon = Icons.Default.Description,
            onClick = { UrlOpener.openTerms(context) }
        )
        GroupRow(
            stringResource(R.string.privacy_policy),
            icon = Icons.Default.PrivacyTip,
            onClick = { UrlOpener.openPrivacy(context) }
        )
        GroupRow(stringResource(R.string.licenses), icon = Icons.Default.Source, onClick = navigation.toLicenses)
        GroupRow(stringResource(R.string.version), supporting = version, icon = Icons.Default.Info)
    }
}

@Composable
private fun SettingsDialogs(uiState: SettingsUiState, viewModel: SettingsViewModel) {
    val context: Context = LocalContext.current
    uiState.clearPrompt?.let { prompt ->
        ClearDataDialog(
            prompt = prompt,
            onExport = {
                viewModel.dismissClear()
                viewModel.exportData()
            },
            onClear = viewModel::clearAllData,
            onDismiss = viewModel::dismissClear
        )
    }
    uiState.importPrompt?.let { prompt ->
        ImportDialog(prompt, onImport = viewModel::confirmImport, onDismiss = viewModel::dismissImport)
    }
    uiState.cancellation?.let { stats ->
        CancellationDialog(
            stats = stats,
            onManageSubscription = { UrlOpener.openSubscriptions(context) }.takeIf { uiState.canManageInGooglePlay },
            onDismiss = viewModel::closeCancellation
        )
    }
    if (uiState.showDeleteConfirmation) {
        DeleteAccountDialog(
            confirmText = uiState.deleteConfirmText,
            isDeleting = uiState.isDeletingAccount,
            error = uiState.deleteError,
            onConfirmTextChange = viewModel::updateDeleteConfirmText,
            onManageSubscription = { UrlOpener.openSubscriptions(context) }.takeIf { uiState.canManageInGooglePlay },
            onDelete = viewModel::deleteAccount,
            onDismiss = viewModel::hideDeleteConfirmation
        )
    }
    uiState.signOutPrompt?.let { prompt ->
        SignOutDialog(
            prompt = prompt,
            isBusy = uiState.isSigningOut,
            onConfirm = viewModel::confirmSignOut,
            onDismiss = viewModel::dismissSignOut
        )
    }
}

@Composable
private fun SwitchRow(
    title: String,
    checked: Boolean,
    onChange: (Boolean) -> Unit,
    icon: ImageVector,
    supporting: String? = null,
    isError: Boolean = false,
    enabled: Boolean = true
) {
    GroupRow(
        title = title,
        supporting = supporting,
        supportingColor = if (isError) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant,
        icon = icon,
        modifier = Modifier.toggleable(checked, enabled = enabled, role = Role.Switch, onValueChange = onChange),
        trailing = { Switch(checked = checked, onCheckedChange = null, enabled = enabled) }
    )
}

/** File managers disagree on what a .json file is. */
private val IMPORT_TYPES = arrayOf("application/json", "text/*", "application/octet-stream")

@Composable
private fun Progress() = CircularProgressIndicator(Modifier.size(24.dp), strokeWidth = 2.dp)
