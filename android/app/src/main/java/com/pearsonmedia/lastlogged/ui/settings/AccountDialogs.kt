package com.pearsonmedia.lastlogged.ui.settings

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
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
import com.pearsonmedia.lastlogged.util.ExportDocument

sealed interface SignOutPrompt {
    data object Confirm : SignOutPrompt

    /** Uploading failed; signing out now loses [count] changes. */
    data class LoseChanges(val count: Int) : SignOutPrompt
}

@Composable
fun SignOutDialog(
    prompt: SignOutPrompt,
    isBusy: Boolean,
    onConfirm: () -> Unit,
    onDismiss: () -> Unit
) {
    AlertDialog(
        onDismissRequest = { if (!isBusy) onDismiss() },
        title = {
            Text(
                stringResource(
                    when (prompt) {
                        SignOutPrompt.Confirm -> R.string.sign_out_confirm_title
                        is SignOutPrompt.LoseChanges -> R.string.sign_out_unsynced_title
                    }
                )
            )
        },
        text = {
            Text(
                when (prompt) {
                    SignOutPrompt.Confirm -> stringResource(R.string.sign_out_confirm_body)
                    is SignOutPrompt.LoseChanges ->
                        pluralStringResource(R.plurals.sign_out_unsynced_body, prompt.count, prompt.count)
                }
            )
        },
        confirmButton = {
            TextButton(onClick = onConfirm, enabled = !isBusy) {
                if (isBusy) {
                    CircularProgressIndicator(modifier = Modifier.size(20.dp), strokeWidth = 2.dp)
                } else {
                    Text(
                        stringResource(
                            when (prompt) {
                                SignOutPrompt.Confirm -> R.string.sign_out
                                is SignOutPrompt.LoseChanges -> R.string.sign_out_anyway
                            }
                        ),
                        color = MaterialTheme.colorScheme.error
                    )
                }
            }
        },
        dismissButton = {
            TextButton(onClick = onDismiss, enabled = !isBusy) { Text(stringResource(R.string.cancel)) }
        }
    )
}

@Composable
fun DeleteAccountDialog(
    confirmText: String,
    isDeleting: Boolean,
    error: String?,
    onConfirmTextChange: (String) -> Unit,
    onManageSubscription: (() -> Unit)?,
    onDelete: () -> Unit,
    onDismiss: () -> Unit
) {
    AlertDialog(
        onDismissRequest = { if (!isDeleting) onDismiss() },
        title = { Text(stringResource(R.string.delete_account)) },
        text = {
            Column(modifier = Modifier.verticalScroll(rememberScrollState())) {
                Text(stringResource(R.string.delete_account_warning))
                Spacer(modifier = Modifier.height(12.dp))
                if (onManageSubscription != null) {
                    Text(stringResource(R.string.delete_account_subscription))
                    TextButton(onClick = onManageSubscription) {
                        Text(stringResource(R.string.manage_subscription))
                    }
                } else {
                    Text(stringResource(R.string.delete_account_subscription_elsewhere))
                    Spacer(modifier = Modifier.height(12.dp))
                }
                OutlinedTextField(
                    value = confirmText,
                    onValueChange = onConfirmTextChange,
                    label = { Text(stringResource(R.string.delete_account_confirm)) },
                    enabled = !isDeleting,
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth()
                )
                error?.let {
                    Spacer(modifier = Modifier.height(12.dp))
                    Text(
                        text = it,
                        color = MaterialTheme.colorScheme.error,
                        style = MaterialTheme.typography.bodyMedium,
                        modifier = Modifier.semantics { liveRegion = LiveRegionMode.Assertive }
                    )
                }
            }
        },
        confirmButton = {
            TextButton(
                onClick = onDelete,
                enabled = confirmText.trim() == DELETE_CONFIRMATION && !isDeleting
            ) {
                if (isDeleting) {
                    CircularProgressIndicator(modifier = Modifier.size(20.dp), strokeWidth = 2.dp)
                } else {
                    Text(stringResource(R.string.delete), color = MaterialTheme.colorScheme.error)
                }
            }
        },
        dismissButton = {
            TextButton(onClick = onDismiss, enabled = !isDeleting) { Text(stringResource(R.string.cancel)) }
        }
    )
}

/** What the user types to confirm; `delete_account_confirm` names the same word. */
const val DELETE_CONFIRMATION = "DELETE"

/** What clearing everything would delete. [syncs] when an account holds a copy too. */
data class ClearPrompt(val trackers: Int, val entries: Int, val syncs: Boolean)

@Composable
fun ClearDataDialog(prompt: ClearPrompt, onExport: () -> Unit, onClear: () -> Unit, onDismiss: () -> Unit) {
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(stringResource(R.string.clear_data_title)) },
        text = {
            Column(
                modifier = Modifier.verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(12.dp)
            ) {
                Text(
                    stringResource(
                        R.string.clear_data_body,
                        pluralStringResource(R.plurals.tracker_count, prompt.trackers, prompt.trackers),
                        pluralStringResource(R.plurals.entry_count, prompt.entries, prompt.entries)
                    )
                )
                Text(stringResource(if (prompt.syncs) R.string.clear_data_synced else R.string.clear_data_local))
                Text(stringResource(R.string.clear_data_keep))
                OutlinedButton(onClick = onExport) { Text(stringResource(R.string.export_first)) }
            }
        },
        confirmButton = {
            TextButton(onClick = onClear) {
                Text(stringResource(R.string.delete_everything), color = MaterialTheme.colorScheme.error)
            }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text(stringResource(R.string.cancel)) } }
    )
}

/** A file waiting for a yes, with what's in it. */
data class ImportPrompt(val document: ExportDocument, val trackers: Int, val entries: Int)

@Composable
fun ImportDialog(prompt: ImportPrompt, onImport: () -> Unit, onDismiss: () -> Unit) {
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(stringResource(R.string.import_title)) },
        text = {
            Column(
                modifier = Modifier.verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(12.dp)
            ) {
                Text(
                    stringResource(
                        R.string.import_body,
                        pluralStringResource(R.plurals.tracker_count, prompt.trackers, prompt.trackers),
                        pluralStringResource(R.plurals.entry_count, prompt.entries, prompt.entries)
                    )
                )
                Text(stringResource(R.string.import_keeps))
            }
        },
        confirmButton = { TextButton(onClick = onImport) { Text(stringResource(R.string.import_action)) } },
        dismissButton = { TextButton(onClick = onDismiss) { Text(stringResource(R.string.cancel)) } }
    )
}
