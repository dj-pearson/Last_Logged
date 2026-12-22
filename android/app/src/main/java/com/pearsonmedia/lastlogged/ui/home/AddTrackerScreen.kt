package com.pearsonmedia.lastlogged.ui.home

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ExposedDropdownMenuAnchorType
import androidx.compose.material3.ExposedDropdownMenuBox
import androidx.compose.material3.ExposedDropdownMenuDefaults
import androidx.compose.material3.FilterChip
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalResources
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.hilt.navigation.compose.hiltViewModel
import com.pearsonmedia.lastlogged.R
import com.pearsonmedia.lastlogged.data.local.entity.TrackerCategory
import com.pearsonmedia.lastlogged.ui.components.AppScaffold
import com.pearsonmedia.lastlogged.ui.components.GroupRow
import com.pearsonmedia.lastlogged.ui.components.IconBadge
import com.pearsonmedia.lastlogged.ui.components.IconPickerSheet
import com.pearsonmedia.lastlogged.ui.components.LoadingState
import com.pearsonmedia.lastlogged.ui.components.MessageState
import com.pearsonmedia.lastlogged.ui.components.RowGroup
import com.pearsonmedia.lastlogged.ui.components.ScreenColumn
import com.pearsonmedia.lastlogged.ui.components.TrackerIcons
import com.pearsonmedia.lastlogged.util.InputSanitizer
import com.pearsonmedia.lastlogged.util.ReminderUnit

/** Creates a tracker, or edits the one in the route's `trackerId`. */
@Composable
fun AddTrackerScreen(
    onNavigateBack: () -> Unit,
    onNavigateToPaywall: () -> Unit,
    onNavigateToCategories: () -> Unit = {},
    viewModel: AddTrackerViewModel = hiltViewModel()
) {
    val form by viewModel.form.collectAsState()
    val isMissing by viewModel.isMissing.collectAsState()
    val categories by viewModel.categories.collectAsState()
    val saveState by viewModel.saveState.collectAsState()
    var confirmLeaving by rememberSaveable { mutableStateOf(false) }
    val isSaving = saveState == SaveState.SAVING || saveState == SaveState.SAVED

    LaunchedEffect(saveState) {
        when (saveState) {
            SaveState.SAVED -> onNavigateBack()
            SaveState.LIMIT_REACHED -> {
                viewModel.onLimitShown()
                onNavigateToPaywall()
            }
            else -> Unit
        }
    }

    val leave = { if (viewModel.hasChanges && !isSaving) confirmLeaving = true else onNavigateBack() }
    // Reads the form, so this turns on with the first change.
    BackHandler(enabled = form != null && viewModel.hasChanges && !isSaving) { confirmLeaving = true }

    AppScaffold(
        title = stringResource(if (viewModel.isEditing) R.string.edit_tracker_title else R.string.add_tracker_title),
        onBack = leave,
        navigationIcon = Icons.Default.Close,
        navigationLabel = stringResource(R.string.close),
        actions = {
            Button(
                onClick = viewModel::save,
                enabled = form?.isValid == true && !isSaving,
                modifier = Modifier.padding(end = 12.dp)
            ) {
                Text(stringResource(R.string.save))
            }
        }
    ) { padding ->
        val current = form
        if (isMissing) {
            MessageState(
                title = stringResource(R.string.tracker_not_found_title),
                body = stringResource(R.string.tracker_not_found_body),
                actionLabel = stringResource(R.string.back_a11y),
                onAction = onNavigateBack,
                modifier = Modifier.padding(padding)
            )
        } else if (current == null) {
            LoadingState(Modifier.padding(padding))
        } else {
            ScreenColumn(padding, verticalArrangement = Arrangement.Top) {
                TrackerFormFields(
                    form = current,
                    categories = categories,
                    onChange = viewModel::update,
                    onEditCategories = onNavigateToCategories
                )
                if (saveState == SaveState.FAILED) {
                    Text(
                        text = stringResource(R.string.error_save_failed),
                        color = MaterialTheme.colorScheme.error,
                        style = MaterialTheme.typography.bodyMedium,
                        modifier = Modifier
                            .padding(top = 16.dp)
                            .semantics { liveRegion = LiveRegionMode.Assertive }
                    )
                }
            }
        }
    }

    if (confirmLeaving) {
        AlertDialog(
            onDismissRequest = { confirmLeaving = false },
            title = { Text(stringResource(R.string.discard_title)) },
            text = { Text(stringResource(R.string.discard_body)) },
            confirmButton = {
                TextButton(onClick = onNavigateBack) {
                    Text(stringResource(R.string.discard), color = MaterialTheme.colorScheme.error)
                }
            },
            dismissButton = {
                TextButton(onClick = { confirmLeaving = false }) { Text(stringResource(R.string.keep_editing)) }
            }
        )
    }
}

@Composable
private fun TrackerFormFields(
    form: TrackerForm,
    categories: List<TrackerCategory>,
    onChange: ((TrackerForm) -> TrackerForm) -> Unit,
    onEditCategories: () -> Unit
) {
    var pickingIcon by rememberSaveable { mutableStateOf(false) }
    val category = categories.firstOrNull { it.id == form.categoryId }
    val remaining = InputSanitizer.remainingCharacters(form.name, InputSanitizer.MAX_TRACKER_NAME)

    Column(verticalArrangement = Arrangement.spacedBy(16.dp)) {
        OutlinedTextField(
            value = form.name,
            onValueChange = { name ->
                onChange { it.copy(name = InputSanitizer.limit(name, InputSanitizer.MAX_TRACKER_NAME)) }
            },
            label = { Text(stringResource(R.string.tracker_name_label)) },
            placeholder = { Text(stringResource(R.string.tracker_name_example)) },
            supportingText = if (remaining < 20) {
                { Text(pluralStringResource(R.plurals.characters_remaining, remaining, remaining)) }
            } else {
                null
            },
            singleLine = true,
            keyboardOptions = KeyboardOptions(
                capitalization = KeyboardCapitalization.Sentences,
                imeAction = ImeAction.Done
            ),
            modifier = Modifier.fillMaxWidth()
        )
        CategoryField(category, categories, onEditCategories) { id -> onChange { it.copy(categoryId = id) } }
        RowGroup {
            GroupRow(
                title = stringResource(R.string.icon_label),
                supporting = stringResource(
                    TrackerIcons.find(form.iconName)?.label ?: R.string.icon_from_other_device
                ),
                onClick = { pickingIcon = true },
                trailing = { IconBadge(TrackerIcons.vector(form.iconName), category?.colorHex) }
            )
        }
        ReminderFields(form, onChange)
    }

    if (pickingIcon) {
        IconPickerSheet(
            selected = form.iconName,
            onDismiss = { pickingIcon = false },
            onSelect = { icon ->
                onChange { it.copy(iconName = icon) }
                pickingIcon = false
            }
        )
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun CategoryField(
    selected: TrackerCategory?,
    categories: List<TrackerCategory>,
    onEditCategories: () -> Unit,
    onSelect: (String) -> Unit
) {
    var expanded by rememberSaveable { mutableStateOf(false) }
    ExposedDropdownMenuBox(expanded = expanded, onExpandedChange = { expanded = it }) {
        OutlinedTextField(
            value = selected?.name.orEmpty(),
            onValueChange = {},
            readOnly = true,
            label = { Text(stringResource(R.string.category_label)) },
            trailingIcon = { ExposedDropdownMenuDefaults.TrailingIcon(expanded = expanded) },
            modifier = Modifier
                .fillMaxWidth()
                .menuAnchor(ExposedDropdownMenuAnchorType.PrimaryNotEditable)
        )
        ExposedDropdownMenu(expanded = expanded, onDismissRequest = { expanded = false }) {
            categories.forEach { category ->
                DropdownMenuItem(
                    text = { Text(category.name) },
                    onClick = {
                        onSelect(category.id)
                        expanded = false
                    }
                )
            }
            HorizontalDivider()
            DropdownMenuItem(
                text = { Text(stringResource(R.string.edit_categories)) },
                onClick = {
                    expanded = false
                    onEditCategories()
                }
            )
        }
    }
}

@Composable
private fun ReminderFields(form: TrackerForm, onChange: ((TrackerForm) -> TrackerForm) -> Unit) {
    Surface(color = MaterialTheme.colorScheme.surfaceContainerLow, shape = RoundedCornerShape(16.dp)) {
        Column {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                modifier = Modifier
                    .fillMaxWidth()
                    .toggleable(
                        value = form.remind,
                        role = Role.Switch,
                        onValueChange = { on -> onChange { it.copy(remind = on) } }
                    )
                    .heightIn(min = 60.dp)
                    .padding(horizontal = 16.dp, vertical = 12.dp)
            ) {
                Text(
                    stringResource(R.string.reminder_switch),
                    style = MaterialTheme.typography.bodyLarge,
                    modifier = Modifier.weight(1f)
                )
                Switch(checked = form.remind, onCheckedChange = null)
            }
            if (form.remind) {
                Column(
                    Modifier.padding(start = 16.dp, end = 16.dp, bottom = 16.dp),
                    verticalArrangement = Arrangement.spacedBy(12.dp)
                ) {
                    OutlinedTextField(
                        value = form.every,
                        onValueChange = { text ->
                            if (text.length <= 4 && text.all(Char::isDigit)) onChange { it.copy(every = text) }
                        },
                        label = { Text(stringResource(R.string.reminder_every_label)) },
                        isError = !form.isReminderValid,
                        supportingText = {
                            Text(
                                if (form.isReminderValid) reminderSummary(form.intervalDays ?: 0)
                                else stringResource(R.string.reminder_interval_invalid),
                                modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite }
                            )
                        },
                        keyboardOptions = KeyboardOptions(
                            keyboardType = KeyboardType.Number,
                            imeAction = ImeAction.Done
                        ),
                        singleLine = true,
                        modifier = Modifier.fillMaxWidth()
                    )
                    UnitPicker(form.unit) { unit -> onChange { it.copy(unit = unit) } }
                }
            }
        }
    }
}

@Composable
private fun reminderSummary(days: Int): String = ReminderUnit.describe(LocalResources.current, days)

/** One row of segments, or chips that wrap when the text is too large for four in a row. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun UnitPicker(selected: ReminderUnit, onSelect: (ReminderUnit) -> Unit) {
    if (LocalDensity.current.fontScale > 1.3f) {
        FlowRow(Modifier.selectableGroup(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            ReminderUnit.entries.forEach { unit ->
                FilterChip(
                    selected = selected == unit,
                    onClick = { onSelect(unit) },
                    label = { Text(stringResource(unit.label)) },
                    modifier = Modifier.semantics { role = Role.RadioButton }
                )
            }
        }
        return
    }
    SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth()) {
        ReminderUnit.entries.forEachIndexed { index, unit ->
            SegmentedButton(
                selected = selected == unit,
                onClick = { onSelect(unit) },
                shape = SegmentedButtonDefaults.itemShape(index, ReminderUnit.entries.size),
                // The filled segment shows the choice; a check would squeeze the text.
                icon = {}
            ) {
                Text(stringResource(unit.label), maxLines = 1)
            }
        }
    }
}
