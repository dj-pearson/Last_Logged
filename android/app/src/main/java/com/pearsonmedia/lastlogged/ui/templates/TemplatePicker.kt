package com.pearsonmedia.lastlogged.ui.templates

import com.pearsonmedia.lastlogged.data.repository.TrackerQuota
import com.pearsonmedia.lastlogged.data.repository.TrackerRepository
import com.pearsonmedia.lastlogged.util.CategoryTemplates
import com.pearsonmedia.lastlogged.util.TemplateChoice
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.update
import javax.inject.Inject

/** The templates ticked in setup or on the templates screen, never more than the plan has room for. */
class TemplatePicker @Inject constructor(
    private val repository: TrackerRepository,
    private val quota: TrackerQuota
) {
    private val _selected = MutableStateFlow<Set<TemplateChoice>>(emptySet())
    val selected: StateFlow<Set<TemplateChoice>> = _selected.asStateFlow()

    /** Templates that already have an active tracker. */
    val added: Flow<Set<TemplateChoice>> = repository.getActiveItems().map { items ->
        CategoryTemplates.all.filter { choice -> items.any { choice.matches(it.name) } }.toSet()
    }

    /** Returns false, changing nothing, when another one wouldn't fit. */
    suspend fun toggle(choice: TemplateChoice): Boolean {
        if (choice in _selected.value) {
            _selected.update { it - choice }
            return true
        }
        if (!quota.canCreateTracker(repository.getActiveItemCount() + _selected.value.size)) return false
        _selected.update { it + choice }
        return true
    }

    /** Safe to repeat: whatever was added before is left out. */
    suspend fun addSelected(): Int = repository.addTemplates(_selected.value)
}
