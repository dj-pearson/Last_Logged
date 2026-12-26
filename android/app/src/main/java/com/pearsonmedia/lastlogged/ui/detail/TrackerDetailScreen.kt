package com.pearsonmedia.lastlogged.ui.detail

import android.text.format.DateUtils
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Edit
import androidx.compose.material.icons.filled.EditCalendar
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalResources
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.hilt.navigation.compose.hiltViewModel
import com.pearsonmedia.lastlogged.R
import com.pearsonmedia.lastlogged.data.local.entity.CompletionLog
import com.pearsonmedia.lastlogged.data.local.entity.TrackerCategory
import com.pearsonmedia.lastlogged.data.local.entity.TrackerItem
import com.pearsonmedia.lastlogged.data.repository.LogStats
import com.pearsonmedia.lastlogged.ui.components.AppScaffold
import com.pearsonmedia.lastlogged.ui.components.IconBadge
import com.pearsonmedia.lastlogged.ui.components.LoadingState
import com.pearsonmedia.lastlogged.ui.components.LogFeedback
import com.pearsonmedia.lastlogged.ui.components.LogSheet
import com.pearsonmedia.lastlogged.ui.components.MessageState
import com.pearsonmedia.lastlogged.ui.components.SectionTitle
import com.pearsonmedia.lastlogged.ui.components.TrackerIcons
import com.pearsonmedia.lastlogged.ui.components.contentWidth
import com.pearsonmedia.lastlogged.ui.components.rememberNow
import com.pearsonmedia.lastlogged.ui.home.UrgencyLabel
import com.pearsonmedia.lastlogged.util.ReminderUnit
import com.pearsonmedia.lastlogged.util.TimeFormatUtil

/** @param onNavigateBack null beside the list on a wide screen, where there's nothing to go back to. */
@Composable
fun TrackerDetailScreen(
    onNavigateBack: (() -> Unit)?,
    onNavigateHome: () -> Unit,
    onNavigateToPaywall: () -> Unit,
    onNavigateToEdit: () -> Unit,
    viewModel: TrackerDetailViewModel = hiltViewModel()
) {
    val uiState by viewModel.uiState.collectAsState()
    val undoOffer by viewModel.undoOffer.collectAsState()
    val error by viewModel.error.collectAsState()
    val limitReached by viewModel.limitReached.collectAsState()
    var logging by rememberSaveable { mutableStateOf(false) }
    var editingEntryId by rememberSaveable { mutableStateOf<String?>(null) }
    val item = uiState.item
    val now = rememberNow()

    LaunchedEffect(limitReached) {
        if (limitReached) {
            viewModel.onLimitShown()
            onNavigateToPaywall()
        }
    }

    AppScaffold(
        title = item?.name.orEmpty(),
        onBack = onNavigateBack,
        actions = {
            if (item != null) {
                IconButton(onClick = onNavigateToEdit) {
                    Icon(Icons.Default.Edit, contentDescription = stringResource(R.string.edit_tracker_title))
                }
                if (!item.isArchived) DetailMenu(onArchive = viewModel::archive)
            }
        },
        snackbarHost = {
            LogFeedback(undoOffer, error, viewModel::undo, viewModel::onUndoExpired, viewModel::dismissError)
        }
    ) { padding ->
        when {
            uiState.isLoading -> LoadingState(Modifier.padding(padding))
            uiState.failed -> MessageState(
                title = stringResource(R.string.load_failed_title),
                body = stringResource(R.string.load_failed_body),
                actionLabel = stringResource(R.string.retry),
                onAction = viewModel::retry,
                modifier = Modifier.padding(padding)
            )
            item == null -> MessageState(
                title = stringResource(R.string.tracker_not_found_title),
                body = stringResource(R.string.tracker_not_found_body),
                actionLabel = stringResource(R.string.go_home),
                onAction = onNavigateHome,
                modifier = Modifier.padding(padding)
            )
            else -> LazyColumn(
                modifier = Modifier.fillMaxSize(),
                contentPadding = PaddingValues(
                    top = padding.calculateTopPadding(),
                    bottom = padding.calculateBottomPadding() + 24.dp
                ),
                horizontalAlignment = Alignment.CenterHorizontally
            ) {
                item(key = "hero") {
                    Hero(item, uiState.category, now, Modifier.contentWidth(20.dp))
                }
                item(key = "actions") {
                    if (item.isArchived) {
                        ArchivedNotice(viewModel::restore, Modifier.contentWidth(20.dp))
                    } else {
                        LogActions({ viewModel.log() }, { logging = true }, Modifier.contentWidth(20.dp))
                    }
                }
                item(key = "stats") { Stats(uiState.stats, item.reminderIntervalDays != null, Modifier.contentWidth(20.dp)) }
                item(key = "history") {
                    SectionTitle(stringResource(R.string.history), Modifier.contentWidth())
                }
                if (uiState.logs.isEmpty()) {
                    item(key = "no_history") {
                        Text(
                            text = stringResource(R.string.history_empty),
                            style = MaterialTheme.typography.bodyLarge,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                            modifier = Modifier.contentWidth(20.dp)
                        )
                    }
                }
                itemsIndexed(uiState.logs, key = { _, log -> log.id }) { index, log ->
                    HistoryEntry(
                        log = log,
                        isFirst = index == 0,
                        isLast = index == uiState.logs.lastIndex,
                        onClick = { editingEntryId = log.id },
                        modifier = Modifier
                            .contentWidth(8.dp)
                            .animateItem()
                    )
                }
                if (uiState.hiddenEntries > 0) {
                    item(key = "hidden") {
                        HiddenHistory(uiState.hiddenEntries, onNavigateToPaywall, Modifier.contentWidth(20.dp))
                    }
                }
                if (uiState.hasOlder) {
                    item(key = "older") {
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

    if (logging && item != null) {
        LogSheet(
            trackerName = item.name,
            onDismiss = { logging = false },
            onLog = { completedAt, notes ->
                viewModel.log(completedAt, notes)
                logging = false
            }
        )
    }

    uiState.logs.firstOrNull { it.id == editingEntryId }?.let { log ->
        LogSheet(
            trackerName = item?.name.orEmpty(),
            entry = log,
            onDismiss = { editingEntryId = null },
            onDelete = {
                viewModel.deleteEntry(log)
                editingEntryId = null
            },
            onLog = { completedAt, notes ->
                viewModel.editEntry(log, completedAt, notes)
                editingEntryId = null
            }
        )
    }
}

@Composable
private fun DetailMenu(onArchive: () -> Unit) {
    var open by remember { mutableStateOf(false) }
    Box {
        IconButton(onClick = { open = true }) {
            Icon(Icons.Default.MoreVert, contentDescription = stringResource(R.string.more_options))
        }
        DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
            DropdownMenuItem(
                text = { Text(stringResource(R.string.archive)) },
                onClick = {
                    open = false
                    onArchive()
                }
            )
        }
    }
}

/** The app's one question, answered as large as it deserves. */
@Composable
private fun Hero(item: TrackerItem, category: TrackerCategory?, now: Long, modifier: Modifier) {
    val every = ReminderUnit.describe(LocalResources.current, item.reminderIntervalDays)
    Column(
        modifier
            .padding(top = 8.dp, bottom = 20.dp)
            .semantics(mergeDescendants = true) { liveRegion = LiveRegionMode.Polite }
    ) {
        IconBadge(TrackerIcons.vector(item.iconName), category?.colorHex, size = 56.dp)
        Spacer(Modifier.height(16.dp))
        Text(
            text = TimeFormatUtil.elapsed(LocalResources.current, item.lastCompletedAt, now),
            style = MaterialTheme.typography.displaySmall
        )
        if (item.reminderIntervalDays != null) {
            Spacer(Modifier.height(4.dp))
            UrgencyLabel(item, now)
        }
        Spacer(Modifier.height(8.dp))
        Text(
            text = category?.let { stringResource(R.string.category_and_reminder, it.name, every) } ?: every,
            style = MaterialTheme.typography.bodyLarge,
            color = MaterialTheme.colorScheme.onSurfaceVariant
        )
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun LogActions(onLog: () -> Unit, onLogWithDetails: () -> Unit, modifier: Modifier) {
    FlowRow(
        modifier.padding(bottom = 20.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp),
        // Under each other when the text is too large for side by side.
        maxItemsInEachRow = if (LocalDensity.current.fontScale > 1.3f) 1 else 2
    ) {
        Button(onClick = onLog, modifier = Modifier.heightIn(min = 52.dp).weight(1f)) {
            Icon(Icons.Default.Check, contentDescription = null, modifier = Modifier.size(20.dp))
            Spacer(Modifier.width(8.dp))
            Text(stringResource(R.string.log_now))
        }
        FilledTonalButton(onClick = onLogWithDetails, modifier = Modifier.heightIn(min = 52.dp).weight(1f)) {
            Icon(Icons.Default.EditCalendar, contentDescription = null, modifier = Modifier.size(20.dp))
            Spacer(Modifier.width(8.dp))
            Text(stringResource(R.string.log_other_time))
        }
    }
}

@Composable
private fun ArchivedNotice(onRestore: () -> Unit, modifier: Modifier) {
    Surface(
        color = MaterialTheme.colorScheme.secondaryContainer,
        shape = RoundedCornerShape(16.dp),
        modifier = modifier.padding(bottom = 20.dp)
    ) {
        Column(Modifier.padding(16.dp)) {
            Text(stringResource(R.string.archived_notice), style = MaterialTheme.typography.bodyLarge)
            Spacer(Modifier.height(12.dp))
            Button(onClick = onRestore) { Text(stringResource(R.string.restore)) }
        }
    }
}

/** Three numbers in a row, or under each other when the text is too large for that. */
@Composable
private fun Stats(stats: LogStats, hasReminder: Boolean, modifier: Modifier) {
    val average = stats.averageIntervalDays
        ?.let { pluralStringResource(R.plurals.length_days, it, it) }
        ?: stringResource(R.string.stat_none)
    val values = listOf(
        stringResource(R.string.stat_total_logs) to stats.total.toString(),
        stringResource(R.string.stat_streak) to stats.streak.toString(),
        stringResource(R.string.stat_avg_interval) to average
    )
    Column(modifier) {
        Surface(color = MaterialTheme.colorScheme.surfaceContainerLow, shape = RoundedCornerShape(16.dp)) {
            StatValues(values)
        }
        if (hasReminder) {
            Text(
                stringResource(R.string.stat_streak_explained),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.padding(start = 16.dp, top = 8.dp, end = 16.dp)
            )
        }
    }
}

@Composable
private fun StatValues(values: List<Pair<String, String>>) {
    if (LocalDensity.current.fontScale > 1.3f) {
        Column(Modifier.padding(horizontal = 16.dp, vertical = 8.dp)) {
            values.forEach { (label, value) ->
                Row(
                    Modifier
                        .fillMaxWidth()
                        .padding(vertical = 6.dp)
                        .semantics(mergeDescendants = true) { },
                    horizontalArrangement = Arrangement.spacedBy(12.dp)
                ) {
                    StatLabel(label, Modifier.weight(1f))
                    Text(value, style = MaterialTheme.typography.titleLarge)
                }
            }
        }
    } else {
        Row(Modifier.padding(16.dp), horizontalArrangement = Arrangement.spacedBy(16.dp)) {
            values.forEach { (label, value) ->
                Column(Modifier.weight(1f).semantics(mergeDescendants = true) { }) {
                    Text(value, style = MaterialTheme.typography.titleLarge)
                    StatLabel(label)
                }
            }
        }
    }
}

@Composable
private fun StatLabel(text: String, modifier: Modifier = Modifier) = Text(
    text,
    style = MaterialTheme.typography.bodyMedium,
    color = MaterialTheme.colorScheme.onSurfaceVariant,
    modifier = modifier
)

@Composable
private fun HistoryEntry(
    log: CompletionLog,
    isFirst: Boolean,
    isLast: Boolean,
    onClick: () -> Unit,
    modifier: Modifier
) {
    val line = MaterialTheme.colorScheme.outlineVariant
    val context = LocalContext.current
    Row(
        modifier = modifier
            .height(IntrinsicSize.Min)
            .clickable(onClickLabel = stringResource(R.string.edit_entry), onClick = onClick)
            .padding(horizontal = 12.dp)
    ) {
        Box(Modifier.width(24.dp).fillMaxHeight(), contentAlignment = Alignment.TopCenter) {
            Column {
                Box(Modifier.width(2.dp).height(20.dp).background(if (isFirst) Color.Transparent else line))
                if (!isLast) Box(Modifier.width(2.dp).weight(1f).background(line))
            }
            Box(
                Modifier
                    .padding(top = 15.dp)
                    .size(10.dp)
                    .background(MaterialTheme.colorScheme.primary, CircleShape)
            )
        }
        Column(
            Modifier
                .weight(1f)
                .heightIn(min = 48.dp)
                .padding(start = 12.dp, top = 10.dp, bottom = 10.dp)
        ) {
            Text(
                text = DateUtils.formatDateTime(
                    context,
                    log.completedAt,
                    DateUtils.FORMAT_SHOW_WEEKDAY or DateUtils.FORMAT_ABBREV_ALL or
                        DateUtils.FORMAT_SHOW_DATE or DateUtils.FORMAT_SHOW_YEAR or DateUtils.FORMAT_SHOW_TIME
                ),
                style = MaterialTheme.typography.bodyLarge
            )
            log.notes?.takeIf { it.isNotBlank() }?.let {
                Text(
                    text = it,
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
            }
        }
    }
}

@Composable
private fun HiddenHistory(count: Int, onNavigateToPaywall: () -> Unit, modifier: Modifier) {
    Column(modifier.padding(top = 12.dp)) {
        Text(
            pluralStringResource(R.plurals.history_hidden, count, count),
            style = MaterialTheme.typography.bodyMedium
        )
        TextButton(onClick = onNavigateToPaywall) { Text(stringResource(R.string.see_full_history)) }
    }
}
