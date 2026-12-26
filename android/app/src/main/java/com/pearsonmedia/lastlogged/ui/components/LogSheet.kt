package com.pearsonmedia.lastlogged.ui.components

import android.text.format.DateFormat
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.AssistChip
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.DatePicker
import androidx.compose.material3.DatePickerDialog
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.SelectableDates
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TimePicker
import androidx.compose.material3.rememberDatePickerState
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.material3.rememberTimePickerState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.pearsonmedia.lastlogged.R
import com.pearsonmedia.lastlogged.data.local.entity.CompletionLog
import com.pearsonmedia.lastlogged.util.AppClock
import com.pearsonmedia.lastlogged.util.InputSanitizer
import com.pearsonmedia.lastlogged.util.LogDates
import java.time.Instant
import java.time.LocalDate
import java.time.LocalTime
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun LogSheet(
    trackerName: String,
    onDismiss: () -> Unit,
    entry: CompletionLog? = null,
    onDelete: () -> Unit = {},
    onLog: (completedAt: Long?, notes: String?) -> Unit
) {
    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    ) {
        LogForm(trackerName, entry, onDelete, onLog)
    }
}

/**
 * Logs a completion that happened at some other time, or with a note. Reports null for
 * the time if the user left it alone, which means the moment of saving, or when it
 * changes an [entry], the time that entry already has.
 */
@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable
fun LogForm(
    trackerName: String,
    entry: CompletionLog? = null,
    onDelete: () -> Unit = {},
    onLog: (completedAt: Long?, notes: String?) -> Unit
) {
    val zone = ZoneId.systemDefault()
    val start = remember { Instant.ofEpochMilli(entry?.completedAt ?: AppClock.now()).atZone(zone) }
    // Kept as numbers so they survive rotation.
    var day by rememberSaveable { mutableLongStateOf(start.toLocalDate().toEpochDay()) }
    var minuteOfDay by rememberSaveable { mutableIntStateOf(start.hour * 60 + start.minute) }
    var changed by rememberSaveable { mutableStateOf(false) }
    var notes by rememberSaveable { mutableStateOf(entry?.notes.orEmpty()) }
    var showDatePicker by rememberSaveable { mutableStateOf(false) }
    var showTimePicker by rememberSaveable { mutableStateOf(false) }
    var isFuture by rememberSaveable { mutableStateOf(false) }

    val date = LocalDate.ofEpochDay(day)
    val time = LocalTime.of(minuteOfDay / 60, minuteOfDay % 60)
    val dateLabel = date.format(DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM))

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .imePadding()
            .verticalScroll(rememberScrollState())
            .padding(horizontal = 20.dp, vertical = 8.dp)
    ) {
        Text(
            text = trackerName,
            style = MaterialTheme.typography.headlineSmall,
            modifier = Modifier.semantics { heading() }
        )
        Spacer(modifier = Modifier.height(16.dp))
        Text(stringResource(R.string.quick_log_when), style = MaterialTheme.typography.labelLarge)
        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            AssistChip(onClick = { showDatePicker = true }, label = { Text(dateLabel) })
            AssistChip(onClick = { showTimePicker = true }, label = { Text(formatTime(time)) })
        }
        if (isFuture) {
            Text(
                text = stringResource(R.string.log_in_future),
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.error,
                modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite }
            )
        }
        Spacer(modifier = Modifier.height(12.dp))

        OutlinedTextField(
            value = notes,
            onValueChange = { notes = InputSanitizer.limit(it, InputSanitizer.MAX_NOTES) },
            label = { Text(stringResource(R.string.quick_log_notes_label)) },
            supportingText = {
                Text(stringResource(R.string.characters_used, notes.length, InputSanitizer.MAX_NOTES))
            },
            modifier = Modifier.fillMaxWidth(),
            minLines = 2,
            maxLines = 6
        )
        Spacer(modifier = Modifier.height(16.dp))

        Button(
            onClick = {
                val completedAt = if (changed) LogDates.toEpochMillis(date, time, zone) else null
                isFuture = completedAt != null && completedAt > AppClock.now()
                if (!isFuture) onLog(completedAt, notes.ifBlank { null })
            },
            modifier = Modifier
                .fillMaxWidth()
                .heightIn(min = 52.dp)
        ) { Text(stringResource(if (entry == null) R.string.quick_log_submit else R.string.save_changes)) }
        if (entry != null) {
            TextButton(
                onClick = onDelete,
                colors = ButtonDefaults.textButtonColors(contentColor = MaterialTheme.colorScheme.error),
                modifier = Modifier
                    .fillMaxWidth()
                    .heightIn(min = 48.dp)
            ) { Text(stringResource(R.string.delete_entry)) }
        }
        Spacer(modifier = Modifier.height(24.dp))
    }

    if (showDatePicker) {
        val today = LogDates.toPickerMillis(Instant.ofEpochMilli(AppClock.now()).atZone(zone).toLocalDate())
        val state = rememberDatePickerState(
            initialSelectedDateMillis = LogDates.toPickerMillis(date),
            selectableDates = remember(today) {
                object : SelectableDates {
                    override fun isSelectableDate(utcTimeMillis: Long) = utcTimeMillis <= today
                    override fun isSelectableYear(year: Int) = year <= LogDates.fromPickerMillis(today).year
                }
            }
        )
        DatePickerDialog(
            onDismissRequest = { showDatePicker = false },
            confirmButton = {
                TextButton(onClick = {
                    state.selectedDateMillis?.let {
                        day = LogDates.fromPickerMillis(it).toEpochDay()
                        changed = true
                        isFuture = false
                    }
                    showDatePicker = false
                }) { Text(stringResource(R.string.ok)) }
            },
            dismissButton = {
                TextButton(onClick = { showDatePicker = false }) { Text(stringResource(R.string.cancel)) }
            }
        ) { DatePicker(state = state) }
    }

    if (showTimePicker) {
        TimeDialog(
            time = time,
            onDismiss = { showTimePicker = false },
            onConfirm = {
                minuteOfDay = it.hour * 60 + it.minute
                changed = true
                isFuture = false
                showTimePicker = false
            }
        )
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun TimeDialog(time: LocalTime, onDismiss: () -> Unit, onConfirm: (LocalTime) -> Unit) {
    val state = rememberTimePickerState(
        initialHour = time.hour,
        initialMinute = time.minute,
        is24Hour = DateFormat.is24HourFormat(LocalContext.current)
    )
    AlertDialog(
        onDismissRequest = onDismiss,
        text = {
            Column(Modifier.verticalScroll(rememberScrollState())) { TimePicker(state = state) }
        },
        confirmButton = {
            TextButton(onClick = { onConfirm(LocalTime.of(state.hour, state.minute)) }) {
                Text(stringResource(R.string.ok))
            }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text(stringResource(R.string.cancel)) } }
    )
}

/** Follows the phone's 12 or 24 hour setting. */
@Composable
fun formatTime(time: LocalTime): String {
    val pattern = if (DateFormat.is24HourFormat(LocalContext.current)) "HH:mm" else "h:mm a"
    return time.format(DateTimeFormatter.ofPattern(pattern))
}
