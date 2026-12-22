package com.pearsonmedia.lastlogged.ui.components

import android.content.Intent
import android.provider.Settings
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.pearsonmedia.lastlogged.R
import com.pearsonmedia.lastlogged.service.AuthenticationResult

/**
 * Keeps [content] composed while the lock is on, so unlocking returns to the same screen
 * with the same half-typed form. It isn't drawn or announced meanwhile.
 *
 * The lock is a dialog because an open sheet or dialog in [content] has its own window,
 * and only a newer window covers that.
 */
@Composable
fun AppLock(
    isLocked: Boolean,
    lastResult: AuthenticationResult?,
    onUnlock: () -> Unit,
    onLeave: () -> Unit,
    content: @Composable () -> Unit
) {
    Box(
        if (isLocked) Modifier.drawWithContent { }.clearAndSetSemantics { } else Modifier
    ) { content() }

    if (isLocked) {
        Dialog(
            onDismissRequest = onLeave,
            properties = DialogProperties(
                dismissOnClickOutside = false,
                usePlatformDefaultWidth = false,
                decorFitsSystemWindows = false
            )
        ) { LockScreen(lastResult, onUnlock) }
    }
}

@Composable
private fun LockScreen(lastResult: AuthenticationResult?, onUnlock: () -> Unit) {
    val context = LocalContext.current
    val nothingEnrolled = lastResult == AuthenticationResult.NothingEnrolled
    Surface(Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.background) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                .verticalScroll(rememberScrollState())
                .safeDrawingPadding()
                .padding(32.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.Center
        ) {
            Icon(
                painterResource(R.drawable.ic_brand_mark),
                contentDescription = null,
                tint = Color.Unspecified,
                modifier = Modifier.size(72.dp)
            )
            Spacer(Modifier.height(24.dp))
            Text(
                text = stringResource(R.string.locked),
                style = MaterialTheme.typography.headlineMedium,
                fontWeight = FontWeight.Bold,
                textAlign = TextAlign.Center,
                modifier = Modifier.semantics { heading() }
            )
            val message = when {
                nothingEnrolled -> stringResource(R.string.lock_nothing_enrolled)
                lastResult is AuthenticationResult.Failed -> lastResult.message
                else -> null
            }
            message?.let {
                Spacer(Modifier.height(12.dp))
                Text(
                    it,
                    style = MaterialTheme.typography.bodyLarge,
                    textAlign = TextAlign.Center,
                    modifier = Modifier.semantics { liveRegion = LiveRegionMode.Assertive }
                )
            }
            Spacer(Modifier.height(24.dp))
            Button(onClick = onUnlock) { Text(stringResource(R.string.unlock)) }
            if (nothingEnrolled) {
                Spacer(Modifier.height(8.dp))
                Button(onClick = { context.startActivity(Intent(Settings.ACTION_SECURITY_SETTINGS)) }) {
                    Text(stringResource(R.string.lock_open_settings))
                }
            }
        }
    }
}
