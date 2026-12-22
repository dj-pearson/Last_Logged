package com.pearsonmedia.lastlogged.ui.components

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.pearsonmedia.lastlogged.R
import com.pearsonmedia.lastlogged.service.FreeTierLimits

/** Counted from this phone's database when the dialog opens. */
data class CancellationStats(
    val activeTrackers: Int,
    /** History entries past the free limit. */
    val hiddenEntries: Int
)

/**
 * Says what the free plan would mean for this user. Information only: the store does
 * the cancelling, and the button that goes to Google Play is never more than one tap away.
 *
 * @param onManageSubscription null when the subscription wasn't bought in Google Play.
 */
@Composable
fun CancellationDialog(
    stats: CancellationStats,
    onManageSubscription: (() -> Unit)?,
    onDismiss: () -> Unit
) {
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(stringResource(R.string.cancellation_title)) },
        text = {
            Column(
                modifier = Modifier.verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(12.dp)
            ) {
                Text(stringResource(R.string.cancellation_when))
                if (stats.activeTrackers > 0) {
                    Text(
                        pluralStringResource(
                            R.plurals.cancellation_trackers,
                            stats.activeTrackers,
                            stats.activeTrackers,
                            FreeTierLimits.MAX_TRACKERS
                        )
                    )
                }
                if (stats.hiddenEntries > 0) {
                    Text(
                        pluralStringResource(
                            R.plurals.cancellation_history, stats.hiddenEntries, stats.hiddenEntries
                        )
                    )
                }
                Text(stringResource(R.string.cancellation_widget))
            }
        },
        confirmButton = {
            if (onManageSubscription != null) {
                TextButton(onClick = onManageSubscription) { Text(stringResource(R.string.manage_subscription)) }
            } else {
                TextButton(onClick = onDismiss) { Text(stringResource(R.string.close)) }
            }
        },
        dismissButton = if (onManageSubscription == null) null else {
            { TextButton(onClick = onDismiss) { Text(stringResource(R.string.close)) } }
        }
    )
}
