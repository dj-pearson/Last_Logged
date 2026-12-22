package com.pearsonmedia.lastlogged.ui.detail

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Edit
import androidx.compose.material.icons.outlined.LocalFireDepartment
import androidx.compose.material.icons.outlined.Schedule
import androidx.compose.material.icons.outlined.TaskAlt
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ExtendedFloatingActionButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LargeTopAppBar
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.hilt.navigation.compose.hiltViewModel
import com.pearsonmedia.lastlogged.R
import com.pearsonmedia.lastlogged.data.repository.LogStats
import com.pearsonmedia.lastlogged.ui.components.LogFeedback
import com.pearsonmedia.lastlogged.ui.components.LogSheet
import androidx.compose.material3.Button
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.TextButton
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.text.style.TextAlign
import com.pearsonmedia.lastlogged.ui.theme.UrgencyColors
import com.pearsonmedia.lastlogged.util.TimeFormatUtil
import java.util.Locale
import android.text.format.DateUtils
import androidx.compose.ui.platform.LocalContext

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun TrackerDetailScreen(
    onNavigateBack: () -> Unit,
    onNavigateHome: () -> Unit,
    onNavigateToPaywall: () -> Unit,
    onNavigateToEdit: () -> Unit,
    viewModel: TrackerDetailViewModel = hiltViewModel()
) {
    val uiState by viewModel.uiState.collectAsState()
    val scrollBehavior = TopAppBarDefaults.exitUntilCollapsedScrollBehavior()
    val undoableLogId by viewModel.undoableLogId.collectAsState()
    val error by viewModel.error.collectAsState()
    var showLogSheet by rememberSaveable { mutableStateOf(false) }

    val urgency = uiState.item?.let {
        TimeFormatUtil.urgencyLevel(it.lastCompletedAt, it.reminderIntervalDays)
    } ?: TimeFormatUtil.UrgencyLevel.NONE

    val (urgencyColor, urgencyTint) = when (urgency) {
        TimeFormatUtil.UrgencyLevel.NONE ->
            MaterialTheme.colorScheme.primary to MaterialTheme.colorScheme.primary.copy(alpha = 0.12f)
        TimeFormatUtil.UrgencyLevel.GOOD -> UrgencyColors.Good to UrgencyColors.GoodSoft
        TimeFormatUtil.UrgencyLevel.DUE_SOON -> UrgencyColors.DueSoon to UrgencyColors.DueSoonSoft
        TimeFormatUtil.UrgencyLevel.OVERDUE -> UrgencyColors.Overdue to UrgencyColors.OverdueSoft
    }

    Scaffold(
        modifier = Modifier.nestedScroll(scrollBehavior.nestedScrollConnection),
        topBar = {
            Box {
                // Gradient background tinted by urgency, behind the large app bar.
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(220.dp)
                        .background(
                            Brush.verticalGradient(
                                colors = listOf(
                                    urgencyTint,
                                    Color.Transparent
                                )
                            )
                        )
                )
                LargeTopAppBar(
                    title = {
                        Text(
                            text = uiState.item?.name.orEmpty(),
                            fontWeight = FontWeight.Bold
                        )
                    },
                    navigationIcon = {
                        IconButton(onClick = onNavigateBack) {
                            Icon(
                                Icons.AutoMirrored.Filled.ArrowBack,
                                contentDescription = stringResource(R.string.back_a11y)
                            )
                        }
                    },
                    actions = {
                        if (uiState.item != null) {
                            IconButton(onClick = onNavigateToEdit) {
                                Icon(Icons.Default.Edit, contentDescription = stringResource(R.string.edit))
                            }
                        }
                    },
                    colors = TopAppBarDefaults.largeTopAppBarColors(
                        containerColor = Color.Transparent,
                        scrolledContainerColor = MaterialTheme.colorScheme.surface
                    ),
                    scrollBehavior = scrollBehavior
                )
            }
        },
        floatingActionButton = {
            if (uiState.item != null) {
                ExtendedFloatingActionButton(
                    onClick = { viewModel.log() },
                    icon = { Icon(Icons.Default.Add, contentDescription = null) },
                    text = { Text(stringResource(R.string.log_now), fontWeight = FontWeight.SemiBold) },
                    containerColor = MaterialTheme.colorScheme.primary,
                    contentColor = MaterialTheme.colorScheme.onPrimary
                )
            }
        },
        snackbarHost = {
            LogFeedback(undoableLogId, error, onUndo = viewModel::undo, onDismissError = viewModel::dismissError)
        }
    ) { padding ->
        if (uiState.isMissing) {
            NotFound(onNavigateHome, Modifier.padding(padding))
        } else if (uiState.isLoading) {
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .padding(padding),
                contentAlignment = Alignment.Center
            ) {
                CircularProgressIndicator()
            }
        } else {
            LazyColumn(
                modifier = Modifier
                    .fillMaxSize()
                    .padding(padding),
                contentPadding = PaddingValues(bottom = 96.dp)
            ) {
                uiState.item?.let { item ->
                    item {
                        HeroSummary(
                            categoryName = uiState.category?.name,
                            lastLoggedLabel = TimeFormatUtil.elapsedTimeString(item.lastCompletedAt),
                            reminderIntervalDays = item.reminderIntervalDays,
                            urgencyColor = urgencyColor
                        )
                    }
                    item {
                        StatsRow(
                            stats = uiState.stats,
                            urgencyColor = urgencyColor
                        )
                    }
                    item {
                        OutlinedButton(
                            onClick = { showLogSheet = true },
                            modifier = Modifier.padding(horizontal = 16.dp, vertical = 4.dp)
                        ) { Text(stringResource(R.string.log_with_details)) }
                    }
                }

                item {
                    Text(
                        text = stringResource(R.string.history),
                        style = MaterialTheme.typography.titleMedium,
                        fontWeight = FontWeight.SemiBold,
                        modifier = Modifier.padding(horizontal = 20.dp, vertical = 12.dp)
                    )
                }

                if (uiState.logs.isEmpty()) {
                    item {
                        Text(
                            text = stringResource(R.string.history_empty),
                            style = MaterialTheme.typography.bodyMedium,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                            modifier = Modifier.padding(horizontal = 20.dp, vertical = 8.dp)
                        )
                    }
                } else {
                    val lastIndex = uiState.logs.lastIndex
                    items(
                        count = uiState.logs.size,
                        key = { uiState.logs[it].id }
                    ) { index ->
                        val log = uiState.logs[index]
                        TimelineEntry(
                            isFirst = index == 0,
                            isLast = index == lastIndex,
                            timestamp = log.completedAt,
                            notes = log.notes,
                            tint = urgencyColor
                        )
                    }
                    if (uiState.hiddenEntries > 0) {
                        item {
                            HiddenHistory(uiState.hiddenEntries, onNavigateToPaywall)
                        }
                    }
                    if (uiState.hasOlder) {
                        item {
                            // Reaching the end asks for the next page.
                            LaunchedEffect(uiState.logs.size) { viewModel.loadOlder() }
                            Box(Modifier.fillMaxWidth().padding(16.dp), contentAlignment = Alignment.Center) {
                                CircularProgressIndicator()
                            }
                        }
                    }
                }
            }
        }
    }

    if (showLogSheet) {
        LogSheet(
            trackerName = uiState.item?.name.orEmpty(),
            onDismiss = { showLogSheet = false },
            onLog = { completedAt, notes ->
                viewModel.log(completedAt, notes)
                showLogSheet = false
            }
        )
    }
}

@Composable
private fun NotFound(onNavigateHome: () -> Unit, modifier: Modifier = Modifier) {
    Column(
        modifier = modifier
            .fillMaxSize()
            .padding(32.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center
    ) {
        Text(
            stringResource(R.string.tracker_not_found_title),
            style = MaterialTheme.typography.headlineSmall,
            textAlign = TextAlign.Center
        )
        Spacer(Modifier.height(8.dp))
        Text(
            stringResource(R.string.tracker_not_found_body),
            style = MaterialTheme.typography.bodyMedium,
            textAlign = TextAlign.Center
        )
        Spacer(Modifier.height(24.dp))
        Button(onClick = onNavigateHome) { Text(stringResource(R.string.go_home)) }
    }
}

@Composable
private fun HiddenHistory(count: Int, onNavigateToPaywall: () -> Unit) {
    Column(Modifier.padding(horizontal = 20.dp, vertical = 12.dp)) {
        Text(
            pluralStringResource(R.plurals.history_hidden, count, count),
            style = MaterialTheme.typography.bodyMedium
        )
        TextButton(onClick = onNavigateToPaywall) { Text(stringResource(R.string.see_full_history)) }
    }
}

@Composable
private fun HeroSummary(
    categoryName: String?,
    lastLoggedLabel: String,
    reminderIntervalDays: Int?,
    urgencyColor: Color
) {
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 20.dp)
            .padding(bottom = 8.dp)
    ) {
        if (!categoryName.isNullOrBlank()) {
            Text(
                text = categoryName.uppercase(Locale.getDefault()),
                style = MaterialTheme.typography.labelMedium,
                fontWeight = FontWeight.SemiBold,
                color = urgencyColor
            )
            Spacer(Modifier.height(4.dp))
        }
        Text(
            text = stringResource(R.string.last_logged_at, lastLoggedLabel),
            style = MaterialTheme.typography.titleMedium,
            color = MaterialTheme.colorScheme.onSurface
        )
        if (reminderIntervalDays == null) {
            Text(
                text = stringResource(R.string.no_reminder),
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )
        } else {
            Text(
                text = pluralStringResource(
                    R.plurals.reminder_every_days,
                    reminderIntervalDays,
                    reminderIntervalDays
                ),
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )
        }
    }
}

@Composable
private fun StatsRow(
    stats: LogStats,
    urgencyColor: Color
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 8.dp),
        horizontalArrangement = Arrangement.spacedBy(12.dp)
    ) {
        StatCard(
            modifier = Modifier.weight(1f),
            icon = Icons.Outlined.LocalFireDepartment,
            label = stringResource(R.string.stat_streak),
            value = stats.streak.toString(),
            accent = urgencyColor
        )
        StatCard(
            modifier = Modifier.weight(1f),
            icon = Icons.Outlined.TaskAlt,
            label = stringResource(R.string.stat_total_logs),
            value = stats.total.toString(),
            accent = MaterialTheme.colorScheme.primary
        )
        StatCard(
            modifier = Modifier.weight(1f),
            icon = Icons.Outlined.Schedule,
            label = stringResource(R.string.stat_avg_interval),
            value = stats.averageIntervalDays
                ?.let { pluralStringResource(R.plurals.length_days, it, it) }
                ?: stringResource(R.string.stat_none),
            accent = MaterialTheme.colorScheme.secondary
        )
    }
}

@Composable
private fun StatCard(
    modifier: Modifier = Modifier,
    icon: ImageVector,
    label: String,
    value: String,
    accent: Color
) {
    Card(
        modifier = modifier,
        shape = RoundedCornerShape(18.dp),
        colors = CardDefaults.cardColors(
            containerColor = MaterialTheme.colorScheme.surfaceVariant
        ),
        elevation = CardDefaults.cardElevation(defaultElevation = 0.dp)
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(14.dp),
            horizontalAlignment = Alignment.Start
        ) {
            Icon(
                imageVector = icon,
                contentDescription = null,
                tint = accent,
                modifier = Modifier.size(22.dp)
            )
            Spacer(Modifier.height(8.dp))
            Text(
                text = value,
                style = MaterialTheme.typography.titleLarge,
                fontWeight = FontWeight.Bold,
                color = MaterialTheme.colorScheme.onSurface
            )
            Text(
                text = label,
                style = MaterialTheme.typography.labelSmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )
        }
    }
}

@Composable
private fun TimelineEntry(
    isFirst: Boolean,
    isLast: Boolean,
    timestamp: Long,
    notes: String?,
    tint: Color
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 20.dp)
            .height(IntrinsicSize.Min)
    ) {
        // Timeline rail with dot
        Column(
            horizontalAlignment = Alignment.CenterHorizontally,
            modifier = Modifier
                .width(20.dp)
                .fillMaxHeight()
        ) {
            Box(
                modifier = Modifier
                    .width(2.dp)
                    .height(12.dp)
                    .background(
                        if (isFirst) Color.Transparent
                        else MaterialTheme.colorScheme.outlineVariant
                    )
            )
            Box(
                modifier = Modifier
                    .size(12.dp)
                    .clip(CircleShape)
                    .background(tint)
            )
            Box(
                modifier = Modifier
                    .width(2.dp)
                    .weight(1f, fill = true)
                    .background(
                        if (isLast) Color.Transparent
                        else MaterialTheme.colorScheme.outlineVariant
                    )
            )
        }

        Spacer(Modifier.width(12.dp))

        Column(
            modifier = Modifier
                .weight(1f)
                .padding(vertical = 8.dp)
        ) {
            Text(
                text = DateUtils.formatDateTime(
                    LocalContext.current,
                    timestamp,
                    DateUtils.FORMAT_SHOW_WEEKDAY or DateUtils.FORMAT_ABBREV_ALL or
                        DateUtils.FORMAT_SHOW_DATE or DateUtils.FORMAT_SHOW_YEAR or DateUtils.FORMAT_SHOW_TIME
                ),
                style = MaterialTheme.typography.bodyMedium,
                fontWeight = FontWeight.Medium,
                color = MaterialTheme.colorScheme.onSurface
            )
            if (!notes.isNullOrBlank()) {
                Spacer(Modifier.height(2.dp))
                Text(
                    text = notes,
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
            }
            Spacer(Modifier.height(8.dp))
        }
    }
}
