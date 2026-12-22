package com.pearsonmedia.lastlogged.ui.home

import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Archive
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material.icons.filled.Schedule
import androidx.compose.material.icons.filled.WarningAmber
import androidx.compose.material.icons.outlined.CheckCircle
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.SwipeToDismissBox
import androidx.compose.material3.SwipeToDismissBoxValue
import androidx.compose.material3.Text
import androidx.compose.material3.rememberSwipeToDismissBoxState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalResources
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.pearsonmedia.lastlogged.R
import com.pearsonmedia.lastlogged.data.local.entity.TrackerCategory
import com.pearsonmedia.lastlogged.data.local.entity.TrackerItem
import com.pearsonmedia.lastlogged.ui.components.IconBadge
import com.pearsonmedia.lastlogged.ui.components.TrackerIcons
import com.pearsonmedia.lastlogged.ui.theme.LastLoggedColors
import com.pearsonmedia.lastlogged.util.AccessibilityUtil
import com.pearsonmedia.lastlogged.util.TimeFormatUtil
import com.pearsonmedia.lastlogged.util.TimeFormatUtil.UrgencyLevel
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/** Everything a row can do. The same list feeds its menu and TalkBack's actions. */
class TrackerRowActions(
    val open: () -> Unit,
    val log: () -> Unit,
    val logWithDetails: () -> Unit,
    val edit: () -> Unit,
    val archive: () -> Unit,
    /** Null when the row is already first, or the list isn't in the custom order. */
    val moveUp: (() -> Unit)? = null,
    val moveDown: (() -> Unit)? = null
)

private class RowAction(val label: String, val run: () -> Unit)

@Composable
fun TrackerRow(
    item: TrackerItem,
    category: TrackerCategory?,
    now: Long,
    actions: TrackerRowActions,
    shape: Shape,
    modifier: Modifier = Modifier,
    isSelected: Boolean = false
) {
    val resources = LocalResources.current
    val dismissState = rememberSwipeToDismissBoxState()
    val scope = rememberCoroutineScope()
    val menu = buildList {
        add(RowAction(stringResource(R.string.log_with_details), actions.logWithDetails))
        add(RowAction(stringResource(R.string.edit), actions.edit))
        actions.moveUp?.let { add(RowAction(stringResource(R.string.move_up), it)) }
        actions.moveDown?.let { add(RowAction(stringResource(R.string.move_down), it)) }
        add(RowAction(stringResource(R.string.archive), actions.archive))
    }
    val spokenActions = listOf(RowAction(stringResource(R.string.log_now), actions.log)) + menu
    val description = AccessibilityUtil.trackerRowDescription(resources, item, now)
    var menuOpen by remember { mutableStateOf(false) }

    SwipeToDismissBox(
        state = dismissState,
        enableDismissFromStartToEnd = false,
        modifier = modifier.clip(shape),
        onDismiss = { value ->
            if (value == SwipeToDismissBoxValue.EndToStart) {
                actions.archive()
                // If archiving fails the row is still here, and shouldn't stay swiped away.
                scope.launch { dismissState.reset() }
            }
        },
        backgroundContent = { ArchiveBackground() }
    ) {
        Surface(
            color = if (isSelected) MaterialTheme.colorScheme.surfaceContainerHighest
            else MaterialTheme.colorScheme.surfaceContainerLow
        ) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                modifier = Modifier.fillMaxWidth()
            ) {
                Row(
                    modifier = Modifier
                        .weight(1f)
                        .combinedClickable(
                            onClick = actions.open,
                            onLongClickLabel = stringResource(R.string.more_actions),
                            onLongClick = { menuOpen = true }
                        )
                        .semantics {
                            contentDescription = description
                            customActions = spokenActions.map { action ->
                                CustomAccessibilityAction(action.label) {
                                    action.run()
                                    true
                                }
                            }
                        }
                        .padding(start = 16.dp, top = 12.dp, bottom = 12.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(14.dp)
                ) {
                    IconBadge(TrackerIcons.vector(item.iconName), category?.colorHex)
                    // The row's own description says all of this in one sentence.
                    Column(Modifier.clearAndSetSemantics { }) {
                        Text(
                            text = item.name,
                            style = MaterialTheme.typography.titleMedium,
                            maxLines = 2,
                            overflow = TextOverflow.Ellipsis
                        )
                        Text(
                            text = TimeFormatUtil.elapsed(resources, item.lastCompletedAt, now),
                            style = MaterialTheme.typography.bodyMedium,
                            color = MaterialTheme.colorScheme.onSurfaceVariant
                        )
                        if (item.reminderIntervalDays != null) UrgencyLabel(item, now)
                    }
                }
                LogButton(item.name, actions.log)
                Box {
                    IconButton(onClick = { menuOpen = true }) {
                        Icon(
                            Icons.Default.MoreVert,
                            contentDescription = stringResource(R.string.more_actions_for, item.name),
                            tint = MaterialTheme.colorScheme.onSurfaceVariant
                        )
                    }
                    DropdownMenu(expanded = menuOpen, onDismissRequest = { menuOpen = false }) {
                        menu.forEach { action ->
                            DropdownMenuItem(
                                text = { Text(action.label) },
                                onClick = {
                                    menuOpen = false
                                    action.run()
                                }
                            )
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun ArchiveBackground() {
    Surface(
        color = MaterialTheme.colorScheme.secondaryContainer,
        contentColor = MaterialTheme.colorScheme.onSecondaryContainer,
        modifier = Modifier
            .fillMaxSize()
            .clearAndSetSemantics { }
    ) {
        Row(
            modifier = Modifier.padding(horizontal = 24.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.End)
        ) {
            Text(stringResource(R.string.archive), style = MaterialTheme.typography.labelLarge)
            Icon(Icons.Default.Archive, contentDescription = null)
        }
    }
}

fun UrgencyLevel.icon(): ImageVector = when (this) {
    UrgencyLevel.OVERDUE -> Icons.Default.WarningAmber
    UrgencyLevel.DUE_SOON -> Icons.Default.Schedule
    else -> Icons.Outlined.CheckCircle
}

/** "4 days overdue" with an icon, so the color is never the only sign. */
@Composable
fun UrgencyLabel(item: TrackerItem, now: Long, modifier: Modifier = Modifier) {
    val level = TimeFormatUtil.urgencyLevel(item, now)
    val color = LastLoggedColors.urgency.of(level)
    Row(modifier, verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
        // Grows with the text beside it.
        val iconSize = with(LocalDensity.current) { 16.sp.toDp() }
        Icon(level.icon(), contentDescription = null, tint = color, modifier = Modifier.size(iconSize))
        Text(
            TimeFormatUtil.status(LocalResources.current, item.lastCompletedAt, item.reminderIntervalDays, now),
            style = MaterialTheme.typography.labelLarge,
            color = color
        )
    }
}

@Composable
private fun LogButton(name: String, onLog: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    var justLogged by remember { mutableStateOf(false) }
    LaunchedEffect(justLogged) {
        if (justLogged) {
            delay(900)
            justLogged = false
        }
    }
    val container by animateColorAsState(
        if (justLogged) colors.primary else colors.primaryContainer, tween(150), label = "logContainer"
    )
    val content by animateColorAsState(
        if (justLogged) colors.onPrimary else colors.onPrimaryContainer, tween(150), label = "logContent"
    )
    IconButton(
        onClick = {
            justLogged = true
            onLog()
        },
        colors = IconButtonDefaults.iconButtonColors(containerColor = container, contentColor = content)
    ) {
        Icon(Icons.Default.Check, contentDescription = stringResource(R.string.log_a11y, name))
    }
}
