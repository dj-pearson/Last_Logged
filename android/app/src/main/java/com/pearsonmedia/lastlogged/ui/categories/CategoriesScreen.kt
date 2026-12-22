package com.pearsonmedia.lastlogged.ui.categories

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ExtendedFloatingActionButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.RadioButton
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.unit.dp
import androidx.hilt.navigation.compose.hiltViewModel
import com.pearsonmedia.lastlogged.R
import com.pearsonmedia.lastlogged.data.local.entity.TrackerCategory
import com.pearsonmedia.lastlogged.ui.components.AppScaffold
import com.pearsonmedia.lastlogged.ui.components.GroupRow
import com.pearsonmedia.lastlogged.ui.components.IconBadge
import com.pearsonmedia.lastlogged.ui.components.IconPickerSheet
import com.pearsonmedia.lastlogged.ui.components.LoadingState
import com.pearsonmedia.lastlogged.ui.components.RowGroup
import com.pearsonmedia.lastlogged.ui.components.ShowError
import com.pearsonmedia.lastlogged.ui.components.TrackerIcons
import com.pearsonmedia.lastlogged.ui.components.contentWidth
import com.pearsonmedia.lastlogged.ui.components.groupShape
import com.pearsonmedia.lastlogged.ui.theme.CategoryPalette
import com.pearsonmedia.lastlogged.ui.theme.parseCategoryColor
import com.pearsonmedia.lastlogged.ui.theme.readableOn
import com.pearsonmedia.lastlogged.util.InputSanitizer

@Composable
fun CategoriesScreen(onNavigateBack: () -> Unit, viewModel: CategoriesViewModel = hiltViewModel()) {
    val rows by viewModel.rows.collectAsState()
    val error by viewModel.error.collectAsState()
    val nameTaken by viewModel.nameTaken.collectAsState()
    val snackbar = remember { SnackbarHostState() }
    // Ids and not objects, so an open form survives rotation. Empty means a new category.
    var editingId by rememberSaveable { mutableStateOf<String?>(null) }
    var deletingId by rememberSaveable { mutableStateOf<String?>(null) }

    AppScaffold(
        title = stringResource(R.string.categories_title),
        onBack = onNavigateBack,
        floatingActionButton = {
            ExtendedFloatingActionButton(
                onClick = { editingId = "" },
                icon = { Icon(Icons.Default.Add, contentDescription = null) },
                text = { Text(stringResource(R.string.new_category)) },
                containerColor = MaterialTheme.colorScheme.primary,
                contentColor = MaterialTheme.colorScheme.onPrimary
            )
        },
        snackbarHost = {
            ShowError(snackbar, error, viewModel::dismissError)
            SnackbarHost(snackbar)
        }
    ) { padding ->
        val list = rows
        if (list == null) {
            LoadingState(Modifier.padding(padding))
        } else {
            LazyColumn(
                modifier = Modifier.fillMaxSize(),
                contentPadding = PaddingValues(
                    top = padding.calculateTopPadding() + 8.dp,
                    bottom = padding.calculateBottomPadding() + 96.dp
                ),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(2.dp)
            ) {
                itemsIndexed(list, key = { _, row -> row.category.id }) { index, row ->
                    CategoryItem(
                        row = row,
                        isFirst = index == 0,
                        isLast = index == list.lastIndex,
                        canDelete = list.size > 1,
                        onEdit = { editingId = row.category.id },
                        onMove = { viewModel.move(row.category, it) },
                        onDelete = { deletingId = row.category.id },
                        modifier = Modifier
                            .contentWidth()
                            .clip(groupShape(index, list.size))
                            .animateItem()
                    )
                }
            }
        }
    }

    editingId?.let { id ->
        val existing = rows.orEmpty().firstOrNull { it.category.id == id }?.category
        if (id.isEmpty() || existing != null) {
            CategorySheet(
                existing = existing,
                nameTaken = nameTaken,
                onNameChanged = viewModel::onNameChanged,
                onDismiss = {
                    viewModel.onNameChanged()
                    editingId = null
                },
                onSave = { draft -> viewModel.save(draft) { editingId = null } }
            )
        }
    }

    rows?.firstOrNull { it.category.id == deletingId }?.let { row ->
        DeleteCategoryDialog(
            row = row,
            others = rows.orEmpty().map { it.category }.filter { it.id != row.category.id },
            onDismiss = { deletingId = null },
            onDelete = { target ->
                viewModel.delete(row.category, target)
                deletingId = null
            }
        )
    }
}

@Composable
private fun CategoryItem(
    row: CategoryRow,
    isFirst: Boolean,
    isLast: Boolean,
    canDelete: Boolean,
    onEdit: () -> Unit,
    onMove: (Int) -> Unit,
    onDelete: () -> Unit,
    modifier: Modifier = Modifier
) {
    var menuOpen by remember { mutableStateOf(false) }
    Surface(color = MaterialTheme.colorScheme.surfaceContainerLow, modifier = modifier) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Row(
                modifier = Modifier
                    .weight(1f)
                    .clickable(onClickLabel = stringResource(R.string.edit), onClick = onEdit)
                    .padding(start = 16.dp, top = 12.dp, bottom = 12.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(14.dp)
            ) {
                IconBadge(TrackerIcons.vector(row.category.iconName), row.category.colorHex)
                Column {
                    Text(row.category.name, style = MaterialTheme.typography.titleMedium)
                    Text(
                        pluralStringResource(R.plurals.tracker_count, row.trackerCount, row.trackerCount),
                        style = MaterialTheme.typography.bodyMedium,
                        color = MaterialTheme.colorScheme.onSurfaceVariant
                    )
                }
            }
            Box {
                IconButton(onClick = { menuOpen = true }) {
                    Icon(Icons.Default.MoreVert, stringResource(R.string.more_actions_for, row.category.name))
                }
                DropdownMenu(expanded = menuOpen, onDismissRequest = { menuOpen = false }) {
                    val options = buildList {
                        add(R.string.edit to onEdit)
                        if (!isFirst) add(R.string.move_up to { onMove(-1) })
                        if (!isLast) add(R.string.move_down to { onMove(1) })
                        if (canDelete) add(R.string.delete to onDelete)
                    }
                    options.forEach { (label, run) ->
                        DropdownMenuItem(
                            text = { Text(stringResource(label)) },
                            onClick = {
                                menuOpen = false
                                run()
                            }
                        )
                    }
                }
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun CategorySheet(
    existing: TrackerCategory?,
    nameTaken: Boolean,
    onNameChanged: () -> Unit,
    onDismiss: () -> Unit,
    onSave: (CategoryDraft) -> Unit
) {
    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    ) { CategoryForm(existing, nameTaken, onNameChanged, onSave) }
}

@Composable
internal fun CategoryForm(
    existing: TrackerCategory?,
    nameTaken: Boolean,
    onNameChanged: () -> Unit,
    onSave: (CategoryDraft) -> Unit
) {
    var name by rememberSaveable { mutableStateOf(existing?.name.orEmpty()) }
    var icon by rememberSaveable { mutableStateOf(existing?.iconName ?: TrackerIcons.DEFAULT) }
    var color by rememberSaveable { mutableStateOf(existing?.colorHex ?: CategoryPalette.first()) }
    var pickingIcon by rememberSaveable { mutableStateOf(false) }

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .verticalScroll(rememberScrollState())
            .padding(horizontal = 20.dp)
            .padding(bottom = 24.dp),
        verticalArrangement = Arrangement.spacedBy(16.dp)
    ) {
        Text(
            stringResource(if (existing == null) R.string.new_category else R.string.edit_category),
            style = MaterialTheme.typography.headlineSmall,
            modifier = Modifier.semantics { heading() }
        )
        OutlinedTextField(
            value = name,
            onValueChange = {
                name = InputSanitizer.limit(it, InputSanitizer.MAX_CATEGORY_NAME)
                onNameChanged()
            },
            label = { Text(stringResource(R.string.category_name_label)) },
            isError = nameTaken,
            supportingText = if (nameTaken) {
                { Text(stringResource(R.string.category_name_taken)) }
            } else {
                null
            },
            singleLine = true,
            keyboardOptions = KeyboardOptions(
                capitalization = KeyboardCapitalization.Words,
                imeAction = ImeAction.Done
            ),
            modifier = Modifier.fillMaxWidth()
        )
        ColorChoices(color) { color = it }
        RowGroup {
            GroupRow(
                title = stringResource(R.string.icon_label),
                supporting = stringResource(TrackerIcons.find(icon)?.label ?: R.string.icon_from_other_device),
                onClick = { pickingIcon = true },
                trailing = { IconBadge(TrackerIcons.vector(icon), color) }
            )
        }
        Button(
            onClick = { onSave(CategoryDraft(existing?.id, name, icon, color)) },
            enabled = name.isNotBlank(),
            modifier = Modifier
                .fillMaxWidth()
                .heightIn(min = 52.dp)
        ) { Text(stringResource(R.string.save)) }
    }

    if (pickingIcon) {
        IconPickerSheet(
            selected = icon,
            onDismiss = { pickingIcon = false },
            onSelect = {
                icon = it
                pickingIcon = false
            }
        )
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun ColorChoices(selected: String, onSelect: (String) -> Unit) {
    // A color set on another device stays available even if it isn't one of ours.
    val colors = CategoryPalette.let { palette ->
        if (palette.any { it.equals(selected, ignoreCase = true) }) palette else listOf(selected) + palette
    }
    Column {
        Text(stringResource(R.string.color_label), style = MaterialTheme.typography.labelLarge)
        FlowRow(Modifier.selectableGroup()) {
            colors.forEachIndexed { index, hex ->
                val color = parseCategoryColor(hex) ?: Color.Gray
                val isSelected = hex.equals(selected, ignoreCase = true)
                val label = stringResource(R.string.color_a11y, index + 1, colors.size)
                Box(
                    contentAlignment = Alignment.Center,
                    modifier = Modifier
                        .size(48.dp)
                        .clip(CircleShape)
                        .selectable(selected = isSelected, role = Role.RadioButton) { onSelect(hex) }
                        .semantics { contentDescription = label }
                        .padding(6.dp)
                        .background(color, CircleShape)
                        .border(
                            if (isSelected) 2.dp else 0.dp,
                            if (isSelected) MaterialTheme.colorScheme.onSurface else Color.Transparent,
                            CircleShape
                        )
                ) {
                    if (isSelected) {
                        Icon(
                            Icons.Default.Check,
                            contentDescription = null,
                            tint = readableOn(color, color),
                            modifier = Modifier.size(20.dp)
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun DeleteCategoryDialog(
    row: CategoryRow,
    others: List<TrackerCategory>,
    onDismiss: () -> Unit,
    onDelete: (moveTrackersTo: String) -> Unit
) {
    var target by rememberSaveable { mutableStateOf(others.first().id) }
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(stringResource(R.string.delete_category_title, row.category.name)) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState())) {
                if (row.trackerCount == 0) {
                    Text(stringResource(R.string.delete_category_empty))
                } else {
                    Text(pluralStringResource(R.plurals.delete_category_move, row.trackerCount, row.trackerCount))
                    Column(Modifier.selectableGroup()) {
                        others.forEach { category ->
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(12.dp),
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .selectable(target == category.id, role = Role.RadioButton) { target = category.id }
                                    .heightIn(min = 48.dp)
                            ) {
                                RadioButton(selected = target == category.id, onClick = null)
                                Text(category.name, style = MaterialTheme.typography.bodyLarge)
                            }
                        }
                    }
                }
            }
        },
        confirmButton = {
            TextButton(onClick = { onDelete(target) }) {
                Text(stringResource(R.string.delete), color = MaterialTheme.colorScheme.error)
            }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text(stringResource(R.string.cancel)) } }
    )
}
