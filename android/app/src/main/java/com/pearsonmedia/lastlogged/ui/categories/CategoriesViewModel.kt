package com.pearsonmedia.lastlogged.ui.categories

import android.content.Context
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.pearsonmedia.lastlogged.R
import com.pearsonmedia.lastlogged.data.local.entity.TrackerCategory
import com.pearsonmedia.lastlogged.data.repository.TrackerRepository
import com.pearsonmedia.lastlogged.service.ErrorReporter
import com.pearsonmedia.lastlogged.util.AppLog
import com.pearsonmedia.lastlogged.util.InputSanitizer
import dagger.hilt.android.lifecycle.HiltViewModel
import dagger.hilt.android.qualifiers.ApplicationContext
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.launch
import javax.inject.Inject

/** [trackerCount] includes archived trackers: they move too when the category goes. */
data class CategoryRow(val category: TrackerCategory, val trackerCount: Int)

/** [id] is null for a new category. */
data class CategoryDraft(val id: String?, val name: String, val iconName: String, val colorHex: String)

@HiltViewModel
class CategoriesViewModel @Inject constructor(
    private val repository: TrackerRepository,
    @ApplicationContext private val context: Context,
    private val errors: ErrorReporter
) : ViewModel() {

    /** Null while it loads. */
    val rows: StateFlow<List<CategoryRow>?> = combine(
        repository.getAllCategories(), repository.getActiveItems(), repository.getArchivedItems()
    ) { categories, active, archived ->
        val counts = (active + archived).groupingBy { it.categoryId }.eachCount()
        categories.sortedBy { it.sortOrder }.map { CategoryRow(it, counts[it.id] ?: 0) }
    }.stateIn(viewModelScope, SharingStarted.WhileSubscribed(5000), null)

    private val _error = MutableStateFlow<String?>(null)
    val error: StateFlow<String?> = _error.asStateFlow()

    /** Null, or why the name in the open form can't be used. */
    private val _nameTaken = MutableStateFlow(false)
    val nameTaken: StateFlow<Boolean> = _nameTaken.asStateFlow()

    fun save(draft: CategoryDraft, onSaved: () -> Unit) {
        val name = InputSanitizer.sanitizeCategoryName(draft.name)
        if (name.isEmpty()) return
        launch {
            val saved = if (draft.id == null) {
                repository.createCategory(name, draft.iconName, draft.colorHex) != null
            } else {
                repository.updateCategory(draft.id, name, draft.iconName, draft.colorHex)
            }
            _nameTaken.value = !saved
            if (saved) onSaved()
        }
    }

    fun onNameChanged() {
        _nameTaken.value = false
    }

    fun move(category: TrackerCategory, by: Int) {
        val ids = rows.value.orEmpty().map { it.category.id }.toMutableList()
        val from = ids.indexOf(category.id)
        if (from < 0 || from + by !in ids.indices) return
        ids.add(from + by, ids.removeAt(from))
        launch { repository.reorderCategories(ids) }
    }

    fun delete(category: TrackerCategory, moveTrackersTo: String) =
        launch { repository.deleteCategory(category.id, moveTrackersTo) }

    fun dismissError() {
        _error.value = null
    }

    private fun launch(action: suspend () -> Unit) {
        viewModelScope.launch {
            try {
                action()
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                AppLog.w("CategoriesViewModel", "Couldn't save a change", e)
                errors.capture(e, "database")
                _error.value = context.getString(R.string.error_category_failed)
            }
        }
    }
}
