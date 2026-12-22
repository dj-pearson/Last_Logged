package com.pearsonmedia.lastlogged.ui.onboarding

import android.appwidget.AppWidgetManager
import android.content.ComponentName
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.NotificationsActive
import androidx.compose.material.icons.outlined.TaskAlt
import androidx.compose.material.icons.outlined.Widgets
import androidx.compose.material3.Button
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.hilt.navigation.compose.hiltViewModel
import com.pearsonmedia.lastlogged.R
import com.pearsonmedia.lastlogged.service.FreeTierLimits
import com.pearsonmedia.lastlogged.ui.components.rememberNotificationPermissionRequest
import com.pearsonmedia.lastlogged.ui.templates.templateChecklist
import com.pearsonmedia.lastlogged.ui.widget.LastLoggedWidgetReceiver
import com.pearsonmedia.lastlogged.util.AccessibilityUtil
import com.pearsonmedia.lastlogged.util.TemplateChoice
import kotlinx.coroutines.launch

private enum class Page { WELCOME, TEMPLATES, NOTIFICATIONS, WIDGET }

@Composable
fun OnboardingScreen(
    onComplete: () -> Unit,
    viewModel: OnboardingViewModel = hiltViewModel()
) {
    val state by viewModel.state.collectAsState()
    val selected by viewModel.selected.collectAsState()
    val added by viewModel.added.collectAsState()
    val limitReached by viewModel.limitReached.collectAsState()
    val pages = remember { Page.entries.filter { it != Page.NOTIFICATIONS || viewModel.asksForNotifications } }
    val pagerState = rememberPagerState(pageCount = { pages.size })
    val scope = rememberCoroutineScope()
    val reduceMotion = AccessibilityUtil.rememberReduceMotion()
    val busy = state == SetupState.SAVING || state == SetupState.DONE
    val isLast = pagerState.currentPage == pages.lastIndex

    LaunchedEffect(state) { if (state == SetupState.DONE) onComplete() }

    fun goTo(page: Int) {
        scope.launch {
            if (reduceMotion) pagerState.scrollToPage(page) else pagerState.animateScrollToPage(page)
        }
    }
    BackHandler(enabled = pagerState.currentPage > 0) { goTo(pagerState.currentPage - 1) }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .safeDrawingPadding()
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .heightIn(min = 56.dp)
                .padding(horizontal = 16.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            LinearProgressIndicator(
                progress = { (pagerState.currentPage + 1f) / pages.size },
                modifier = Modifier.weight(1f)
            )
            if (!isLast) {
                TextButton(onClick = viewModel::finish, enabled = !busy) { Text(stringResource(R.string.skip)) }
            }
        }

        HorizontalPager(state = pagerState, userScrollEnabled = !busy, modifier = Modifier.weight(1f)) { index ->
            when (pages[index]) {
                Page.WELCOME -> InfoPage(
                    icon = Icons.Outlined.TaskAlt,
                    title = stringResource(R.string.onboarding_welcome_headline),
                    body = stringResource(R.string.onboarding_welcome_body)
                )
                Page.TEMPLATES -> TemplatesPage(
                    selected, added, viewModel.hasLimit, limitReached, enabled = !busy, onToggle = viewModel::toggle
                )
                Page.NOTIFICATIONS -> NotificationsPage(viewModel::onNotificationsAnswered)
                Page.WIDGET -> WidgetPage()
            }
        }

        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(16.dp),
            horizontalAlignment = Alignment.CenterHorizontally
        ) {
            if (state == SetupState.FAILED) {
                Text(
                    stringResource(R.string.error_generic),
                    color = MaterialTheme.colorScheme.error,
                    style = MaterialTheme.typography.bodyMedium,
                    modifier = Modifier
                        .padding(bottom = 8.dp)
                        .semantics { liveRegion = LiveRegionMode.Polite }
                )
            }
            Button(
                onClick = { if (isLast) viewModel.finish() else goTo(pagerState.currentPage + 1) },
                enabled = !busy,
                modifier = Modifier
                    .fillMaxWidth()
                    .heightIn(min = 48.dp)
            ) {
                Text(stringResource(if (isLast) R.string.get_started else R.string.continue_action))
            }
            if (pagerState.currentPage > 0) {
                TextButton(onClick = { goTo(pagerState.currentPage - 1) }, enabled = !busy) {
                    Text(stringResource(R.string.back))
                }
            }
        }
    }
}

@Composable
private fun InfoPage(
    icon: ImageVector,
    title: String,
    body: String,
    action: @Composable () -> Unit = {}
) {
    Column(
        modifier = Modifier
            .fillMaxSize()
            .verticalScroll(rememberScrollState())
            .padding(32.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center
    ) {
        Box(
            modifier = Modifier
                .size(112.dp)
                .background(MaterialTheme.colorScheme.primaryContainer, CircleShape),
            contentAlignment = Alignment.Center
        ) {
            Icon(
                imageVector = icon,
                contentDescription = null,
                tint = MaterialTheme.colorScheme.onPrimaryContainer,
                modifier = Modifier.size(56.dp)
            )
        }
        Spacer(Modifier.height(32.dp))
        Text(
            text = title,
            style = MaterialTheme.typography.headlineMedium,
            fontWeight = FontWeight.Bold,
            textAlign = TextAlign.Center,
            modifier = Modifier.semantics { heading() }
        )
        Spacer(Modifier.height(16.dp))
        Text(
            text = body,
            style = MaterialTheme.typography.bodyLarge,
            textAlign = TextAlign.Center,
            color = MaterialTheme.colorScheme.onSurfaceVariant
        )
        Spacer(Modifier.height(24.dp))
        action()
    }
}

@Composable
private fun TemplatesPage(
    selected: Set<TemplateChoice>,
    added: Set<TemplateChoice>,
    hasLimit: Boolean,
    limitReached: Boolean,
    enabled: Boolean,
    onToggle: (TemplateChoice) -> Unit
) {
    Column(Modifier.fillMaxSize()) {
        Column(Modifier.padding(horizontal = 16.dp, vertical = 8.dp)) {
            Text(
                text = stringResource(R.string.onboarding_categories_title),
                style = MaterialTheme.typography.headlineSmall,
                fontWeight = FontWeight.Bold,
                modifier = Modifier.semantics { heading() }
            )
            Spacer(Modifier.height(4.dp))
            Text(
                text = if (hasLimit) {
                    pluralStringResource(
                        R.plurals.onboarding_pick_limited, FreeTierLimits.MAX_TRACKERS, FreeTierLimits.MAX_TRACKERS
                    )
                } else {
                    stringResource(R.string.onboarding_pick_any)
                },
                style = MaterialTheme.typography.bodyMedium,
                color = if (limitReached) MaterialTheme.colorScheme.error
                else MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite }
            )
        }
        LazyColumn(Modifier.weight(1f)) { templateChecklist(selected, added, enabled, onToggle) }
    }
}

@Composable
private fun NotificationsPage(onAnswered: () -> Unit) {
    var answered by rememberSaveable { mutableStateOf(false) }
    val request = rememberNotificationPermissionRequest {
        answered = true
        onAnswered()
    }
    InfoPage(
        icon = Icons.Outlined.NotificationsActive,
        title = stringResource(R.string.notifications_rationale_title),
        body = stringResource(R.string.notifications_rationale_body)
    ) {
        FilledTonalButton(onClick = request, enabled = !answered) {
            Text(stringResource(if (answered) R.string.notifications_answered else R.string.notifications_turn_on))
        }
    }
}

@Composable
private fun WidgetPage() {
    val context = LocalContext.current
    val manager = remember { AppWidgetManager.getInstance(context) }
    val canPin = remember { manager.isRequestPinAppWidgetSupported }
    InfoPage(
        icon = Icons.Outlined.Widgets,
        title = stringResource(R.string.onboarding_widget_title),
        body = stringResource(R.string.onboarding_widget_subtitle)
    ) {
        if (canPin) {
            FilledTonalButton(
                onClick = {
                    manager.requestPinAppWidget(
                        ComponentName(context, LastLoggedWidgetReceiver::class.java), null, null
                    )
                }
            ) { Text(stringResource(R.string.onboarding_widget_add)) }
        } else {
            Text(
                text = stringResource(R.string.onboarding_widget_steps),
                style = MaterialTheme.typography.bodyMedium,
                modifier = Modifier.fillMaxWidth()
            )
        }
    }
}
