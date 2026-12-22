package com.pearsonmedia.lastlogged.ui.components

import android.Manifest
import android.content.Context
import android.content.Intent
import android.os.Build
import android.provider.Settings
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.res.stringResource
import com.pearsonmedia.lastlogged.R

/** Returns a function that shows the system's permission dialog. Before Android 13 there is none. */
@Composable
fun rememberNotificationPermissionRequest(onAnswer: () -> Unit): () -> Unit {
    val launcher = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { onAnswer() }
    return {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            launcher.launch(Manifest.permission.POST_NOTIFICATIONS)
        } else {
            onAnswer()
        }
    }
}

/** Shown once, when the first tracker with a reminder exists. */
@Composable
fun NotificationRationale(onAnswered: () -> Unit) {
    val request = rememberNotificationPermissionRequest(onAnswered)
    AlertDialog(
        onDismissRequest = onAnswered,
        title = { Text(stringResource(R.string.notifications_rationale_title)) },
        text = { Text(stringResource(R.string.notifications_rationale_body)) },
        confirmButton = {
            TextButton(onClick = request) { Text(stringResource(R.string.notifications_turn_on)) }
        },
        dismissButton = {
            TextButton(onClick = onAnswered) { Text(stringResource(R.string.not_now)) }
        }
    )
}

/** The only way back once the user has said no twice. */
fun openNotificationSettings(context: Context) = context.startActivity(
    Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
        .putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
)
