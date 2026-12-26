package com.pearsonmedia.lastlogged.ui.home

import com.pearsonmedia.lastlogged.data.local.entity.TrackerCategory
import com.pearsonmedia.lastlogged.data.local.entity.TrackerItem
import com.pearsonmedia.lastlogged.util.TimeFormatUtil
import com.pearsonmedia.lastlogged.util.WidgetItems

enum class HomeSort { MOST_OVERDUE, NAME, CUSTOM }

/** How the user last left the list. Kept between launches. */
data class HomeView(
    val sort: HomeSort = HomeSort.MOST_OVERDUE,
    val overdueOnly: Boolean = false,
    val categoryId: String? = null
) {
    val isFiltered: Boolean get() = overdueOnly || categoryId != null
}

/** Rows under a heading. [category] is null when the sort mixes categories. */
data class HomeSection(val category: TrackerCategory?, val items: List<TrackerItem>)

/** The home list worked out from the data and the user's choices, with nothing of Android in it. */
data class HomeList(
    val sections: List<HomeSection>,
    /** Of all trackers, whatever the filters hide. */
    val dueCount: Int,
    /** What comes due first when nothing is due yet. */
    val next: TrackerItem?,
    /** The categories worth a filter, in the user's order. */
    val usedCategories: List<TrackerCategory>
) {
    val isEmpty: Boolean get() = sections.all { it.items.isEmpty() }

    companion object {
        fun of(
            items: List<TrackerItem>,
            categories: List<TrackerCategory>,
            view: HomeView,
            query: String,
            now: Long
        ): HomeList {
            val text = query.trim()
            val usedCategories = inOrder(categories).filter { category -> items.any { it.categoryId == category.id } }
            // A category filter can outlive its category, or the last tracker in it.
            val categoryId = view.categoryId?.takeIf { id -> usedCategories.any { it.id == id } }
            val names = categories.associate { it.id to it.name }
            val shown = items.filter { item ->
                (!view.overdueOnly || TimeFormatUtil.isOverdue(item, now)) &&
                    (categoryId == null || item.categoryId == categoryId) &&
                    (text.isEmpty() || item.name.contains(text, ignoreCase = true) ||
                        names[item.categoryId].orEmpty().contains(text, ignoreCase = true))
            }
            val byUrgency = WidgetItems.topOverdue(items, items.size, now)
            val sections = when (view.sort) {
                HomeSort.MOST_OVERDUE ->
                    listOf(HomeSection(null, WidgetItems.topOverdue(shown, shown.size, now)))
                HomeSort.NAME ->
                    listOf(HomeSection(null, shown.sortedWith(compareBy(String.CASE_INSENSITIVE_ORDER) { it.name })))
                HomeSort.CUSTOM -> grouped(shown, categories)
            }
            return HomeList(
                sections = sections,
                dueCount = items.count { TimeFormatUtil.isOverdue(it, now) },
                next = byUrgency.firstOrNull { it.reminderIntervalDays != null && !TimeFormatUtil.isOverdue(it, now) },
                usedCategories = usedCategories
            )
        }

        /** Every tracker's id in the custom order with [id] moved [by] places in its category. Null if it can't. */
        fun moved(items: List<TrackerItem>, categories: List<TrackerCategory>, id: String, by: Int): List<String>? {
            val groups = grouped(items, categories).map { section -> section.items.map { it.id }.toMutableList() }
            val group = groups.firstOrNull { id in it } ?: return null
            val from = group.indexOf(id)
            val to = from + by
            if (to !in group.indices) return null
            group.add(to, group.removeAt(from))
            return groups.flatten()
        }

        private fun grouped(items: List<TrackerItem>, categories: List<TrackerCategory>): List<HomeSection> {
            val byCategory = items.sortedBy { it.sortOrder }.groupBy { it.categoryId }
            val known = inOrder(categories).mapNotNull { category ->
                byCategory[category.id]?.let { HomeSection(category, it) }
            }
            // A sync can bring a tracker a moment before its category.
            val rest = byCategory.filterKeys { id -> categories.none { it.id == id } }.values.flatten()
            return if (rest.isEmpty()) known else known + HomeSection(null, rest)
        }

        private fun inOrder(categories: List<TrackerCategory>) = categories.sortedBy { it.sortOrder }
    }
}
