package com.pearsonmedia.lastlogged.ui.components

import android.content.Context
import android.os.Build
import android.os.VibrationEffect
import android.os.Vibrator
import android.view.HapticFeedbackConstants
import android.view.View
import androidx.compose.material3.SnackbarDuration
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.SnackbarResult
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.res.stringResource
import com.pearsonmedia.lastlogged.R

/**
 * The buzz, the Undo offer and any error after a change. The snackbar host announces its
 * messages and keeps them up longer for people who asked Android for more time.
 */
@Composable
fun LogFeedback(
    offer: UndoOffer?,
    error: String?,
    onUndo: () -> Unit,
    onExpired: (UndoOffer) -> Unit,
    onDismissError: () -> Unit,
    modifier: Modifier = Modifier
) {
    val context = LocalContext.current
    val view = LocalView.current
    val undoLabel = stringResource(R.string.undo)
    val host = remember { SnackbarHostState() }
    // Saved, so rotating the phone doesn't buzz again for the same log.
    var felt by rememberSaveable { mutableStateOf<String?>(null) }

    LaunchedEffect(offer?.id) {
        if (offer == null) return@LaunchedEffect
        if (offer.isLog && offer.id != felt) {
            felt = offer.id
            performLogHaptic(context, view)
        }
        val result = host.showSnackbar(offer.message, undoLabel, duration = SnackbarDuration.Long)
        if (result == SnackbarResult.ActionPerformed) onUndo() else onExpired(offer)
    }
    ShowError(host, error, onDismissError)
    SnackbarHost(host, modifier)
}

/** Shows [error] once and says so, which clears it. */
@Composable
fun ShowError(host: SnackbarHostState, error: String?, onShown: () -> Unit) {
    val dismiss = stringResource(R.string.dismiss)
    LaunchedEffect(error) {
        if (error == null) return@LaunchedEffect
        host.showSnackbar(error, dismiss, duration = SnackbarDuration.Long)
        onShown()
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
