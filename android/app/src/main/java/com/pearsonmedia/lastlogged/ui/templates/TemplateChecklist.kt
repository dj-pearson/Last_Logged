package com.pearsonmedia.lastlogged.ui.templates

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.selection.toggleable
import androidx.compose.material3.Checkbox
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import com.pearsonmedia.lastlogged.R
import com.pearsonmedia.lastlogged.ui.components.IconBadge
import com.pearsonmedia.lastlogged.ui.components.SectionTitle
import com.pearsonmedia.lastlogged.ui.components.TrackerIcons
import com.pearsonmedia.lastlogged.ui.components.contentWidth
import com.pearsonmedia.lastlogged.ui.components.groupShape
import com.pearsonmedia.lastlogged.util.CategoryTemplates
import com.pearsonmedia.lastlogged.util.TemplateChoice

/** Every template under its category. Ones already added are ticked and can't be changed. */
fun LazyListScope.templateChecklist(
    selected: Set<TemplateChoice>,
    added: Set<TemplateChoice>,
    enabled: Boolean,
    onToggle: (TemplateChoice) -> Unit
) {
    CategoryTemplates.all.groupBy { it.category }.forEach { (category, choices) ->
        item(key = category) {
            SectionTitle(category, Modifier.contentWidth())
        }
        val color = CategoryTemplates.defaultCategories.firstOrNull { it.name == category }?.colorHex
        itemsIndexed(choices, key = { _, it -> "${it.category}/${it.template.name}" }) { index, choice ->
            val isAdded = choice in added
            Row(
                verticalAlignment = Alignment.CenterVertically,
                modifier = Modifier
                    .contentWidth()
                    .padding(bottom = 2.dp)
                    .clip(groupShape(index, choices.size))
                    .background(MaterialTheme.colorScheme.surfaceContainerLow)
                    .toggleable(
                        value = isAdded || choice in selected,
                        enabled = enabled && !isAdded,
                        role = Role.Checkbox,
                        onValueChange = { onToggle(choice) }
                    )
                    .heightIn(min = 60.dp)
                    .padding(horizontal = 16.dp, vertical = 10.dp)
            ) {
                IconBadge(TrackerIcons.vector(choice.template.iconName), color)
                Spacer(Modifier.width(14.dp))
                Column(Modifier.weight(1f)) {
                    Text(choice.template.name, style = MaterialTheme.typography.bodyLarge)
                    Text(
                        text = if (isAdded) {
                            stringResource(R.string.template_added)
                        } else {
                            pluralStringResource(
                                R.plurals.reminder_every_days,
                                choice.template.reminderIntervalDays,
                                choice.template.reminderIntervalDays
                            )
                        },
                        style = MaterialTheme.typography.bodyMedium,
                        color = MaterialTheme.colorScheme.onSurfaceVariant
                    )
                }
                Spacer(Modifier.width(14.dp))
                Checkbox(
                    checked = isAdded || choice in selected,
                    enabled = enabled && !isAdded,
                    onCheckedChange = null
                )
            }
        }
    }
}
