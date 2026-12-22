package com.pearsonmedia.lastlogged.data

import androidx.test.ext.junit.runners.AndroidJUnit4
import com.pearsonmedia.lastlogged.data.local.entity.SyncState
import com.pearsonmedia.lastlogged.data.local.entity.SyncStatus
import com.pearsonmedia.lastlogged.data.repository.LogStats
import com.pearsonmedia.lastlogged.data.repository.TrackerLimitException
import com.pearsonmedia.lastlogged.data.repository.TrackerRepository
import com.pearsonmedia.lastlogged.util.CategoryTemplates
import org.junit.Assert.fail
import kotlin.math.roundToInt
import kotlin.math.roundToLong
import com.pearsonmedia.lastlogged.sync.inMemoryDatabase
import io.mockk.mockk
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import com.pearsonmedia.lastlogged.repoFile
import org.json.JSONObject

@RunWith(AndroidJUnit4::class)
class TrackerRepositoryTest {

    private val db = inMemoryDatabase()
    private var notified = 0
    private var limit = Int.MAX_VALUE
    private val repository = TrackerRepository(db, mockk(relaxed = true), { it < limit }) { notified++ }

    @After
    fun close() = db.close()

    private suspend fun assertNotifies(what: String, action: suspend () -> Unit) {
        val before = notified
        action()
        assertEquals("$what should request a sync once", before + 1, notified)
    }

    @Test
    fun `every kind of edit asks for a sync`() = runBlocking {
        val item = repository.createItem("Filter", null, 90, "air")
        assertEquals(1, notified)
        assertNotifies("edit") { repository.updateItem(item.copy(name = "Air filter")) }
        assertNotifies("log") { repository.logCompletion(item.id) }
        val log = repository.getLogsForTracker(item.id).first().single()
        assertNotifies("undo") { repository.deleteLog(log.id) }
        assertNotifies("archive") { repository.archiveItem(item.id) }
        assertNotifies("delete") { repository.deleteItem(item.id) }
        assertNotifies("clear") { repository.clearAllData() }
    }

    @Test
    fun `a tracker always has a category`() = runBlocking {
        val item = repository.createItem("Filter", null, 90, "air")
        val category = repository.getAllCategories().first().single()
        assertEquals("General", category.name)
        assertEquals(category.id, item.categoryId)
    }

    @Test
    fun `undo falls back to the log before it`() = runBlocking {
        val item = repository.createItem("Filter", null, 90, "air")
        repository.logCompletionAt(item.id, 100)
        val last = repository.logCompletionAt(item.id, 200)
        repository.deleteLog(last.id)
        assertEquals(100L, repository.getItemById(item.id)!!.lastCompletedAt)
        assertNotNull("kept as a tombstone", db.syncDao().getAllLogs().single { it.id == last.id }.deletedAt)
    }

    @Test
    fun `an edit is always newer than the version it replaces`() = runBlocking {
        val item = repository.createItem("Filter", null, 90, "air")
        repository.clock = { item.updatedAt - 60_000 } // the phone's clock went back
        repository.updateItem(item.copy(name = "Air filter"))
        val edited = repository.getItemById(item.id)!!
        assertTrue(edited.updatedAt > item.updatedAt)
        assertEquals(SyncStatus.PENDING, edited.syncStatus)
    }

    @Test
    fun `clearing leaves tombstones only when there is an account to tell`() = runBlocking {
        repository.createItem("Filter", null, 90, "air")
        repository.clearAllData()
        assertTrue(db.syncDao().getAllItems().isEmpty())

        val item = repository.createItem("Filter", null, 90, "air")
        db.syncDao().saveState(SyncState(ownerAuthId = "a"))
        repository.clearAllData()
        assertNull(repository.getItemById(item.id))
        assertNotNull(db.syncDao().getAllItems().single().deletedAt)
    }

    private suspend fun assertBlocked(action: suspend () -> Unit) {
        val before = notified
        try {
            action()
            fail("The limit should have stopped this")
        } catch (e: TrackerLimitException) {
            assertEquals("nothing was written", before, notified)
        }
    }

    @Test
    fun `every way to get another active tracker stops at the limit`() = runBlocking {
        val items = (1..6).map { repository.createItem("Tracker $it", null, 30, "air") }
        limit = 5
        assertBlocked { repository.createItem("One more", null, 30, "air") }
        assertBlocked { repository.addTemplates(CategoryTemplates.all.take(1)) }
        repository.archiveItem(items[0].id)
        assertBlocked { repository.unarchiveItem(items[0].id) }

        // Everything a downgraded user already has still works.
        items.drop(1).forEach { repository.logCompletion(it.id) }
        repository.updateItem(items[1].copy(name = "Renamed", isArchived = true))
        assertEquals(5, repository.getActiveItemCount())

        repository.archiveItem(items[1].id)
        repository.unarchiveItem(items[0].id)
        assertEquals(5, repository.getActiveItemCount())
        limit = Int.MAX_VALUE
        repository.unarchiveItem(items[1].id)
        assertEquals(6, repository.getActiveItemCount())
    }

    @Test
    fun `templates go in together or not at all, and never twice`() = runBlocking {
        limit = 5
        assertBlocked { repository.addTemplates(CategoryTemplates.all.take(6)) }
        assertEquals(0, repository.getActiveItemCount())

        val chosen = CategoryTemplates.all.filterIndexed { index, _ -> index % 5 == 0 }.take(4)
        assertEquals(4, repository.addTemplates(chosen))
        assertEquals(0, repository.addTemplates(chosen))
        assertEquals(1, repository.addTemplates(chosen + CategoryTemplates.all[1]))

        val categories = repository.getAllCategories().first().associate { it.id to it.name }
        val items = repository.getActiveItems().first()
        assertEquals(chosen.map { it.template.name } + CategoryTemplates.all[1].template.name, items.map { it.name })
        assertEquals(chosen.map { it.category }, items.take(4).map { categories[it.categoryId] })
        assertEquals(listOf(0, 1, 2, 3, 4), items.map { it.sortOrder })
    }

    @Test
    fun `a log can't be in the future or belong to a deleted tracker`() = runBlocking {
        val item = repository.createItem("Filter", null, 90, "air")
        repository.clock = { 1_000_000 }
        repository.logCompletionAt(item.id, 1_000_000)
        val before = notified
        assertTrue(runCatching { repository.logCompletionAt(item.id, 1_000_001) }.exceptionOrNull() is IllegalArgumentException)
        repository.clock = System::currentTimeMillis
        repository.deleteItem(item.id)
        assertTrue(runCatching { repository.logCompletion(item.id) }.exceptionOrNull() is IllegalArgumentException)
        assertEquals(before + 1, notified)
    }

    @Test
    fun `an older log doesn't move the last completion back`() = runBlocking {
        val item = repository.createItem("Filter", null, 90, "air")
        repository.logCompletionAt(item.id, 500)
        val older = repository.logCompletionAt(item.id, 200)
        assertEquals(500L, repository.getItemById(item.id)!!.lastCompletedAt)
        repository.deleteLog(older.id)
        assertEquals(500L, repository.getItemById(item.id)!!.lastCompletedAt)
    }

    @Test
    fun `stats count every log, not a page of them`() = runBlocking {
        val day = 86_400_000L
        repository.clock = { 1_000 * day }
        val item = repository.createItem("Filter", null, 2, "air")
        assertEquals(LogStats(0, 0, null), repository.observeStats(item.id).first())
        // 150 on schedule, a long gap, then 10 more before it.
        (0 until 150).forEach { repository.logCompletionAt(item.id, (1_000L - it * 2) * day) }
        (0 until 10).forEach { repository.logCompletionAt(item.id, (600L - it * 2) * day) }
        val stats = repository.observeStats(item.id).first()
        assertEquals(160, stats.total)
        assertEquals(150, stats.streak)
        assertEquals((418.0 / 159).roundToInt(), stats.averageIntervalDays)

        // The gap since the last one is already too long.
        repository.clock = { 1_004 * day }
        assertEquals(0, repository.observeStats(item.id).first().streak)
        assertEquals(150, repository.countLogsBeyond(10))
    }

    @Test
    fun `usual gap and streak match the cases shared with iOS`() = runBlocking {
        val day = 86_400_000L
        val vectors = JSONObject(repoFile("LastLoggedTests/stats-vectors.json").readText())
        suspend fun check(name: String, interval: Int?, logs: List<Double>, expected: List<Pair<Double, LogStats>>) {
            repository.clock = { 9_000 * day }
            val item = repository.createItem(name, null, interval, "air")
            logs.forEach { repository.logCompletionAt(item.id, 1_000 * day + (it * day).roundToLong()) }
            for ((now, stats) in expected) {
                repository.clock = { 1_000 * day + (now * day).roundToLong() }
                assertEquals("$name, day $now", stats, repository.observeStats(item.id).first())
            }
        }

        val cases = vectors.getJSONArray("cases")
        assertTrue(cases.length() >= 10)
        for (i in 0 until cases.length()) {
            val case = cases.getJSONObject(i)
            fun int(key: String) = if (case.isNull(key)) null else case.getInt(key)
            val logs = case.getJSONArray("logs")
            check(
                case.getString("name"), int("interval"), List(logs.length()) { logs.getDouble(it) },
                listOf(case.getDouble("now") to LogStats(int("total")!!, int("streak")!!, int("average")))
            )
        }

        val generated = vectors.getJSONObject("generated")
        fun expected(streak: String) =
            LogStats(generated.getInt("total"), generated.getInt(streak), generated.getInt("average"))
        check(
            "generated", generated.getInt("interval"),
            List(150) { 1_000.0 - 2 * it } + List(10) { 600.0 - 2 * it },
            listOf(1_000.0 to expected("streakAt1000"), 1_004.0 to expected("streakAt1004"))
        )
    }

    @Test
    fun `seeding categories twice adds nothing`() = runBlocking {
        val first = repository.seedDefaultCategories()
        assertEquals(first, repository.seedDefaultCategories())
        assertEquals(first.size, repository.getCategoryCount())
    }
}
