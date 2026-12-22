package com.pearsonmedia.lastlogged.ui.components

import android.content.Context
import android.os.Build
import android.os.VibrationEffect
import android.os.Vibrator
import android.view.HapticFeedbackConstants
import android.view.View
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Snackbar
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.pearsonmedia.lastlogged.R

/** The buzz, the Undo offer and any error after logging. */
@Composable
fun LogFeedback(
    undoableLogId: String?,
    error: String?,
    onUndo: () -> Unit,
    onDismissError: () -> Unit,
    modifier: Modifier = Modifier
) {
    val context = LocalContext.current
    val view = LocalView.current
    // Saved, so rotating the phone doesn't buzz again for the same log.
    var felt by rememberSaveable { mutableStateOf<String?>(null) }
    LaunchedEffect(undoableLogId) {
        if (undoableLogId != null && undoableLogId != felt) {
            felt = undoableLogId
            performLogHaptic(context, view)
        }
    }

    Column(
        modifier
            .padding(16.dp)
            .semantics { liveRegion = LiveRegionMode.Polite }
    ) {
        AnimatedVisibility(visible = undoableLogId != null, enter = fadeIn(), exit = fadeOut()) {
            Snackbar(
                action = {
                    TextButton(onClick = onUndo) {
                        Text(stringResource(R.string.undo), color = MaterialTheme.colorScheme.inversePrimary)
                    }
                }
            ) { Text(stringResource(R.string.logged_message)) }
        }
        error?.let {
            Snackbar(
                modifier = Modifier.padding(top = 8.dp),
                action = {
                    TextButton(onClick = onDismissError) {
                        Text(stringResource(R.string.dismiss), color = MaterialTheme.colorScheme.inversePrimary)
                    }
                }
            ) { Text(it) }
        }
    }
}

private fun performLogHaptic(context: Context, view: View) {
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
        view.performHapticFeedback(HapticFeedbackConstants.CONFIRM)
    } else {
        context.getSystemService(Vibrator::class.java)
            ?.vibrate(VibrationEffect.createOneShot(50, VibrationEffect.DEFAULT_AMPLITUDE))
    }
}
