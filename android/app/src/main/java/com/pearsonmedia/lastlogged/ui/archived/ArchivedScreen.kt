package com.pearsonmedia.lastlogged.ui.archived

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.DeleteOutline
import androidx.compose.material.icons.filled.Unarchive
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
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
import androidx.compose.ui.platform.LocalResources
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.hilt.navigation.compose.hiltViewModel
import com.pearsonmedia.lastlogged.R
import com.pearsonmedia.lastlogged.ui.components.AppScaffold
import com.pearsonmedia.lastlogged.ui.components.IconBadge
import com.pearsonmedia.lastlogged.ui.components.LoadingState
import com.pearsonmedia.lastlogged.ui.components.MessageState
import com.pearsonmedia.lastlogged.ui.components.ShowError
import com.pearsonmedia.lastlogged.ui.components.TrackerIcons
import com.pearsonmedia.lastlogged.ui.components.contentWidth
import com.pearsonmedia.lastlogged.ui.components.groupShape
import com.pearsonmedia.lastlogged.ui.components.rememberNow
import com.pearsonmedia.lastlogged.util.TimeFormatUtil

@Composable
fun ArchivedScreen(
    onNavigateBack: () -> Unit,
    onNavigateToDetail: (String) -> Unit,
    onNavigateToPaywall: () -> Unit,
    viewModel: ArchivedViewModel = hiltViewModel()
) {
    val items by viewModel.items.collectAsState()
    val categories by viewModel.categories.collectAsState()
    val message by viewModel.message.collectAsState()
    val limitReached by viewModel.limitReached.collectAsState()
    val snackbar = remember { SnackbarHostState() }
    val resources = LocalResources.current
    val now = rememberNow()
    var deletingId by rememberSaveable { mutableStateOf<String?>(null) }

    LaunchedEffect(limitReached) {
        if (limitReached) {
            viewModel.onLimitShown()
            onNavigateToPaywall()
        }
    }

    AppScaffold(
        title = stringResource(R.string.archived_title),
        onBack = onNavigateBack,
        snackbarHost = {
            ShowError(snackbar, message, viewModel::onMessageShown)
            SnackbarHost(snackbar)
        }
    ) { padding ->
        val archived = items
        when {
            archived == null -> LoadingState(Modifier.padding(padding))
            archived.isEmpty() -> MessageState(
                title = stringResource(R.string.archived_empty_title),
                body = stringResource(R.string.archived_empty_body),
                modifier = Modifier.padding(padding)
            )
            else -> LazyColumn(
                modifier = Modifier.fillMaxSize(),
                contentPadding = padding,
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(2.dp)
            ) {
                item(key = "about") {
                    Text(
                        stringResource(R.string.archived_about),
                        style = MaterialTheme.typography.bodyMedium,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        modifier = Modifier
                            .contentWidth(20.dp)
                            .padding(vertical = 12.dp)
                    )
                }
                itemsIndexed(archived, key = { _, item -> item.id }) { index, item ->
                    Surface(
                        color = MaterialTheme.colorScheme.surfaceContainerLow,
                        shape = groupShape(index, archived.size),
                        modifier = Modifier
                            .contentWidth()
                            .animateItem()
                    ) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Row(
                                modifier = Modifier
                                    .weight(1f)
                                    .clickable { onNavigateToDetail(item.id) }
                                    .padding(start = 16.dp, top = 12.dp, bottom = 12.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(14.dp)
                            ) {
                                IconBadge(
                                    TrackerIcons.vector(item.iconName),
                                    categories.firstOrNull { it.id == item.categoryId }?.colorHex
                                )
                                Column {
                                    Text(item.name, style = MaterialTheme.typography.titleMedium)
                                    Text(
                                        TimeFormatUtil.elapsed(resources, item.lastCompletedAt, now),
                                        style = MaterialTheme.typography.bodyMedium,
                                        color = MaterialTheme.colorScheme.onSurfaceVariant
                                    )
                                }
                            }
                            IconButton(onClick = { viewModel.restore(item) }) {
                                Icon(
                                    Icons.Default.Unarchive,
                                    stringResource(R.string.restore_a11y, item.name),
                                    tint = MaterialTheme.colorScheme.primary
                                )
                            }
                            IconButton(onClick = { deletingId = item.id }) {
                                Icon(
                                    Icons.Default.DeleteOutline,
                                    stringResource(R.string.delete_a11y, item.name),
                                    tint = MaterialTheme.colorScheme.error
                                )
                            }
                        }
                    }
                }
            }
        }
    }

    items?.firstOrNull { it.id == deletingId }?.let { item ->
        AlertDialog(
            onDismissRequest = { deletingId = null },
            title = { Text(stringResource(R.string.delete_tracker_title, item.name)) },
            text = { Text(stringResource(R.string.delete_tracker_body)) },
            confirmButton = {
                TextButton(onClick = {
                    viewModel.delete(item)
                    deletingId = null
                }) { Text(stringResource(R.string.delete), color = MaterialTheme.colorScheme.error) }
            },
            dismissButton = {
                TextButton(onClick = { deletingId = null }) { Text(stringResource(R.string.cancel)) }
            }
        )
    }
}
