package com.pearsonmedia.lastlogged.ui.settings

import android.text.format.DateUtils
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.CloudDone
import androidx.compose.material.icons.filled.CloudOff
import androidx.compose.material.icons.filled.CloudUpload
import androidx.compose.material.icons.filled.ErrorOutline
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.pearsonmedia.lastlogged.R
import com.pearsonmedia.lastlogged.service.SyncProblem
import com.pearsonmedia.lastlogged.service.SyncUiState
import com.pearsonmedia.lastlogged.ui.components.GroupRow
import com.pearsonmedia.lastlogged.util.AppClock

/** One line on what sync is doing, one on when it last worked, and a way to retry. */
@Composable
fun SyncStatusRow(sync: SyncUiState, onRetry: () -> Unit) {
    val failed = sync.problem != null || sync.rejectedCount > 0

    val headline = when {
        sync.isSyncing -> stringResource(R.string.sync_syncing)
        sync.isOffline -> stringResource(R.string.sync_offline)
        sync.problem == SyncProblem.NO_RESPONSE -> stringResource(R.string.sync_error_no_response)
        sync.problem == SyncProblem.SERVER -> stringResource(R.string.sync_error_server)
        sync.rejectedCount > 0 ->
            pluralStringResource(R.plurals.sync_rejected, sync.rejectedCount, sync.rejectedCount)
        sync.pendingCount > 0 ->
            pluralStringResource(R.plurals.sync_pending, sync.pendingCount, sync.pendingCount)
        else -> stringResource(R.string.sync_up_to_date)
    }
    val lastSynced = sync.lastSyncedAt?.let {
        stringResource(
            R.string.sync_last_synced,
            DateUtils.getRelativeTimeSpanString(
                it, AppClock.now(), DateUtils.MINUTE_IN_MILLIS
            ).toString()
        )
    } ?: stringResource(R.string.sync_never)

    GroupRow(
        title = headline,
        supporting = lastSynced,
        icon = when {
            sync.isOffline -> Icons.Default.CloudOff
            failed -> Icons.Default.ErrorOutline
            sync.pendingCount > 0 || sync.isSyncing -> Icons.Default.CloudUpload
            else -> Icons.Default.CloudDone
        },
        iconTint = if (failed && !sync.isOffline && !sync.isSyncing) {
            MaterialTheme.colorScheme.error
        } else {
            MaterialTheme.colorScheme.onSurfaceVariant
        },
        trailing = {
            if (sync.isSyncing) {
                CircularProgressIndicator(modifier = Modifier.size(24.dp), strokeWidth = 2.dp)
            } else if (!sync.isOffline) {
                TextButton(onClick = onRetry) {
                    Text(stringResource(if (failed) R.string.retry else R.string.sync_now))
                }
            }
        },
        modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite }
    )
}
