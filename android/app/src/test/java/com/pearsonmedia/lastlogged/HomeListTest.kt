package com.pearsonmedia.lastlogged

import com.pearsonmedia.lastlogged.data.local.entity.TrackerCategory
import com.pearsonmedia.lastlogged.data.local.entity.TrackerItem
import com.pearsonmedia.lastlogged.ui.home.HomeList
import com.pearsonmedia.lastlogged.ui.home.HomeSort
import com.pearsonmedia.lastlogged.ui.home.HomeView
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class HomeListTest {

    private val now = 1_767_000_000_000
    private val home = TrackerCategory(id = "home", name = "Home", sortOrder = 1)
    private val car = TrackerCategory(id = "car", name = "Car", sortOrder = 0)
    private val unused = TrackerCategory(id = "pets", name = "Pets", sortOrder = 2)
    private val categories = listOf(home, car, unused)

    private fun item(name: String, category: String, order: Int, daysAgo: Int?, every: Int? = 30) = TrackerItem(
        id = name, name = name, categoryId = category, sortOrder = order,
        lastCompletedAt = daysAgo?.let { now - it * 86_400_000L }, reminderIntervalDays = every
    )

    private val items = listOf(
        item("filter", "home", 0, daysAgo = 28),
        item("Batteries", "home", 1, daysAgo = 40),
        item("oil", "car", 0, daysAgo = 90),
        item("Tires", "car", 1, daysAgo = 1),
        item("Plants", "home", 2, daysAgo = 5, every = null)
    )

    private fun list(view: HomeView = HomeView(), query: String = "", items: List<TrackerItem> = this.items) =
        HomeList.of(items, categories, view, query, now)

    private fun HomeList.names() = sections.map { section -> section.items.map { it.name } }

    @Test
    fun `the most overdue come first unless the user chose otherwise`() {
        assertEquals(listOf(listOf("oil", "Batteries", "filter", "Tires", "Plants")), list().names())
        assertEquals(
            listOf(listOf("Batteries", "filter", "oil", "Plants", "Tires")),
            list(HomeView(HomeSort.NAME)).names()
        )
        val custom = list(HomeView(HomeSort.CUSTOM))
        assertEquals(listOf(listOf("oil", "Tires"), listOf("filter", "Batteries", "Plants")), custom.names())
        assertEquals(listOf(car, home), custom.sections.map { it.category })
    }

    @Test
    fun `filters and search narrow the list but not the summary`() {
        val due = list(HomeView(overdueOnly = true))
        assertEquals(listOf(listOf("oil", "Batteries")), due.names())
        assertEquals(listOf(listOf("Batteries")), list(HomeView(overdueOnly = true, categoryId = "home")).names())
        assertEquals("by name", listOf(listOf("Tires")), list(query = " tire ").names())
        assertEquals("by category", listOf(listOf("oil", "Tires")), list(query = "CAR").names())
        assertTrue(list(query = "nothing").isEmpty)
        assertEquals(2, list(query = "nothing").dueCount)
        assertEquals("filter", list().next?.name)
        assertEquals("only categories in use", listOf(car, home), list().usedCategories)
    }

    @Test
    fun `a saved filter for a category that's gone shows everything`() {
        assertEquals(5, list(HomeView(categoryId = "deleted")).names().flatten().size)
        assertEquals(5, list(HomeView(categoryId = "pets")).names().flatten().size)
    }

    @Test
    fun `a tracker whose category hasn't synced yet still shows`() {
        val orphan = item("Orphan", "unknown", 0, daysAgo = 1)
        assertTrue("Orphan" in list(HomeView(HomeSort.CUSTOM), items = items + orphan).names().flatten())
    }

    @Test
    fun `moving stays within the category`() {
        assertEquals(
            listOf("oil", "Tires", "Batteries", "filter", "Plants"),
            HomeList.moved(items, categories, "Batteries", by = -1)
        )
        assertNull(HomeList.moved(items, categories, "oil", by = -1))
        assertNull(HomeList.moved(items, categories, "Plants", by = 1))
        assertNull(HomeList.moved(items, categories, "nope", by = 1))
    }

    @Test
    fun `nothing is next when nothing can come due`() {
        assertNull(list(items = listOf(item("Plants", "home", 0, 5, every = null))).next)
        assertTrue(list(items = emptyList()).isEmpty)
    }
}
