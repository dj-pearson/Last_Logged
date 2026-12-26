package com.pearsonmedia.lastlogged.sync

import androidx.test.ext.junit.runners.AndroidJUnit4
import com.pearsonmedia.lastlogged.data.local.entity.SyncStatus
import com.pearsonmedia.lastlogged.data.sync.SyncException
import com.pearsonmedia.lastlogged.data.sync.SyncTables
import io.ktor.http.HttpMethod
import io.ktor.http.HttpStatusCode
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import org.junit.runner.RunWith

private const val ALICE = "aaaaaaaa-0000-0000-0000-000000000001"
private const val BOB = "bbbbbbbb-0000-0000-0000-000000000002"

@RunWith(AndroidJUnit4::class)
class SyncEngineTest {

    private val server = FakeSupabase().apply {
        profiles[ALICE] = "user-alice"
        profiles[BOB] = "user-bob"
    }
    private val phone = TestPhone(server)
    private val tablet = TestPhone(server)

    @After
    fun close() {
        phone.db.close()
        tablet.db.close()
    }

    private suspend fun expectSyncFailure(phone: TestPhone, authId: String): SyncException {
        try {
            phone.syncAs(authId)
        } catch (e: SyncException) {
            return e
        }
        fail("the pass should have failed")
        error("unreachable")
    }

    private suspend fun assertSameData() {
        assertEquals(phone.dao.getAllCategories().sortedBy { it.id }, tablet.dao.getAllCategories().sortedBy { it.id })
        assertEquals(phone.dao.getAllItems().sortedBy { it.id }, tablet.dao.getAllItems().sortedBy { it.id })
        assertEquals(phone.dao.getAllLogs().sortedBy { it.id }, tablet.dao.getAllLogs().sortedBy { it.id })
    }

    // --- Round trip ---

    @Test
    fun `a second device ends up with identical trackers, categories and history`() = runBlocking {
        val categories = phone.repository.seedDefaultCategories()
        val item = phone.repository.createItem("Oil Change", categories["Car Care"], 90, "oil_barrel")
        val noReminder = phone.repository.createItem("Passport", categories["Personal Care"], null, "badge")
        phone.repository.logCompletionAt(item.id, 1_766_000_000_000)
        phone.repository.logCompletionAt(item.id, 1_766_500_000_000, "Full synthetic")

        val report = phone.syncAs(ALICE)
        assertEquals(0, report.rejected)
        tablet.syncAs(ALICE)
        phone.syncAs(ALICE)

        assertSameData()
        val copy = tablet.repository.getItemById(item.id)!!
        assertEquals(1_766_500_000_000, copy.lastCompletedAt)
        assertEquals(item.createdAt, copy.createdAt)
        assertEquals(item.updatedAt, copy.updatedAt)
        assertNull(tablet.repository.getItemById(noReminder.id)!!.reminderIntervalDays)
        assertEquals(
            listOf("Full synthetic", null),
            tablet.repository.getLogsForTracker(item.id).first().map { it.notes }
        )
        assertEquals(0, phone.dao.countUnsynced())
    }

    @Test
    fun `parents are pushed before children and only what changed is sent`() = runBlocking {
        val item = phone.repository.createItem("Haircut", null, 42, "content_cut")
        phone.repository.logCompletion(item.id)
        phone.syncAs(ALICE)

        val order = server.requests.filter { it.method == HttpMethod.Post }.map { it.url.encodedPath.substringAfterLast('/') }
        assertEquals(listOf(SyncTables.CATEGORIES, SyncTables.TRACKERS, SyncTables.LOGS), order)

        server.requests.clear()
        phone.repository.logCompletion(item.id)
        phone.syncAs(ALICE)
        assertEquals(1, server.upserts(SyncTables.LOGS).size)
        assertEquals(0, server.upserts(SyncTables.TRACKERS).size)
        assertEquals(0, server.upserts(SyncTables.CATEGORIES).size)
        assertEquals(2, server.rows(SyncTables.LOGS).size)
    }

    @Test
    fun `every pushed row carries the profile id, which is looked up once`() = runBlocking {
        val item = phone.repository.createItem("Haircut", null, 42, "content_cut")
        phone.repository.logCompletion(item.id)
        phone.syncAs(ALICE)
        phone.repository.logCompletion(item.id)
        phone.syncAs(ALICE)

        SyncTables.run { listOf(CATEGORIES, TRACKERS, LOGS) }.forEach { table ->
            assertTrue(server.rows(table).isNotEmpty())
            assertTrue(server.rows(table).all { it.text("user_id") == "user-alice" })
        }
        assertEquals(1, server.requests.count { it.url.encodedPath.endsWith("users") })
    }

    // --- Deletes ---

    @Test
    fun `undoing a log removes it everywhere and a pull doesn't bring it back`() = runBlocking {
        val item = phone.repository.createItem("Flu Shot", null, 365, "vaccines")
        phone.repository.logCompletionAt(item.id, 1_000_000)
        val wrong = phone.repository.logCompletionAt(item.id, 2_000_000)
        phone.syncAs(ALICE)
        tablet.syncAs(ALICE)
        assertEquals(2_000_000L, tablet.repository.getItemById(item.id)!!.lastCompletedAt)

        phone.clock += 1_000
        phone.repository.deleteLog(wrong.id)
        assertEquals(1_000_000L, phone.repository.getItemById(item.id)!!.lastCompletedAt)
        phone.syncAs(ALICE)
        phone.syncAs(ALICE)
        tablet.syncAs(ALICE)

        for (device in listOf(phone, tablet)) {
            assertEquals(1, device.repository.getLogCountForTracker(item.id))
            assertEquals(1_000_000L, device.repository.getItemById(item.id)!!.lastCompletedAt)
        }
        assertFalse("no hard deletes", server.requests.any { it.method == HttpMethod.Delete })
        assertNotNull(server.rows(SyncTables.LOGS).single { it.text("id") == wrong.id }.text("deleted_at"))
    }

    @Test
    fun `deleting a tracker reaches the other device`() = runBlocking {
        val item = phone.repository.createItem("Vet", null, 365, "pets")
        phone.repository.logCompletion(item.id)
        phone.syncAs(ALICE)
        tablet.syncAs(ALICE)
        phone.clock += 1_000
        phone.repository.deleteItem(item.id)
        phone.syncAs(ALICE)
        tablet.syncAs(ALICE)
        assertNull(tablet.repository.getItemById(item.id))
        assertTrue(tablet.repository.getActiveItems().first().isEmpty())
        assertTrue(tablet.repository.exportSnapshot().third.isEmpty())
    }

    // --- Conflicts ---

    @Test
    fun `an edit made while the push is running is kept and goes out next time`() = runBlocking {
        val item = phone.repository.createItem("Oil", null, 90, "oil_barrel")
        server.afterUpsert = { table ->
            if (table == SyncTables.TRACKERS) {
                server.afterUpsert = {}
                phone.repository.updateItem(phone.repository.getItemById(item.id)!!.copy(name = "Oil change"))
                phone.repository.logCompletionAt(item.id, 42_000)
            }
        }
        phone.syncAs(ALICE)

        val local = phone.repository.getItemById(item.id)!!
        assertEquals("Oil change", local.name)
        assertEquals(42_000L, local.lastCompletedAt)
        assertEquals(SyncStatus.PENDING, local.syncStatus)

        phone.syncAs(ALICE)
        assertEquals("Oil change", server.rows(SyncTables.TRACKERS).single().text("name"))
        assertEquals(SyncStatus.SYNCED, phone.repository.getItemById(item.id)!!.syncStatus)
    }

    @Test
    fun `the later edit wins when the other device was later`() = runBlocking {
        val item = phone.repository.createItem("Oil", null, 90, "oil_barrel")
        phone.syncAs(ALICE)
        tablet.syncAs(ALICE)

        phone.clock += 1_000
        phone.repository.updateItem(phone.repository.getItemById(item.id)!!.copy(name = "Earlier"))
        tablet.clock += 5_000
        tablet.repository.updateItem(tablet.repository.getItemById(item.id)!!.copy(name = "Later"))
        tablet.syncAs(ALICE)
        phone.syncAs(ALICE)

        assertEquals("Later", phone.repository.getItemById(item.id)!!.name)
        assertEquals("Later", server.rows(SyncTables.TRACKERS).single().text("name"))
        assertEquals(listOf(item.id), phone.conflicts)
    }

    @Test
    fun `the later edit wins when this device was later`() = runBlocking {
        val item = phone.repository.createItem("Oil", null, 90, "oil_barrel")
        phone.syncAs(ALICE)
        tablet.syncAs(ALICE)

        phone.clock += 5_000
        phone.repository.updateItem(phone.repository.getItemById(item.id)!!.copy(name = "Later"))
        tablet.clock += 1_000
        tablet.repository.updateItem(tablet.repository.getItemById(item.id)!!.copy(name = "Earlier"))
        tablet.syncAs(ALICE)
        phone.syncAs(ALICE)
        tablet.syncAs(ALICE)

        assertEquals("Later", phone.repository.getItemById(item.id)!!.name)
        assertEquals("Later", tablet.repository.getItemById(item.id)!!.name)
        assertTrue(phone.conflicts.isEmpty())
    }

    @Test
    fun `a log on one device and a rename on the other both survive`() = runBlocking {
        val item = phone.repository.createItem("Oil", null, 90, "oil_barrel")
        phone.syncAs(ALICE)
        tablet.syncAs(ALICE)

        tablet.clock += 1_000
        tablet.repository.updateItem(tablet.repository.getItemById(item.id)!!.copy(name = "Oil change"))
        phone.clock += 5_000
        phone.repository.logCompletionAt(item.id, 77_000)
        tablet.syncAs(ALICE)
        phone.syncAs(ALICE)
        tablet.syncAs(ALICE)

        for (device in listOf(phone, tablet)) {
            val copy = device.repository.getItemById(item.id)!!
            assertEquals("Oil change", copy.name)
            assertEquals(77_000L, copy.lastCompletedAt)
        }
    }

    @Test
    fun `a log made offline doesn't bring back a tracker deleted elsewhere`() = runBlocking {
        val item = phone.repository.createItem("Vet", null, 365, "pets")
        phone.syncAs(ALICE)
        tablet.syncAs(ALICE)

        phone.clock += 1_000
        phone.repository.deleteItem(item.id)
        tablet.clock += 5_000
        tablet.repository.logCompletion(item.id)
        phone.syncAs(ALICE)
        tablet.syncAs(ALICE)
        phone.syncAs(ALICE)

        for (device in listOf(phone, tablet)) {
            assertTrue(device.repository.getActiveItems().first().isEmpty())
            assertTrue("no entry without its tracker", device.repository.exportSnapshot().third.isEmpty())
        }
    }

    // --- Paging and cursor ---

    private fun seedLogs(count: Int) {
        server.seed(
            SyncTables.CATEGORIES, "id" to "cat", "user_id" to "user-alice", "name" to "Home", "icon_name" to "home",
            "color_hex" to "#1A8A7A", "sort_order" to 0, "is_default" to true,
            "created_at" to "2026-01-01T00:00:00Z", "client_updated_at" to "2026-01-01T00:00:00Z", "deleted_at" to null
        )
        server.seed(
            SyncTables.TRACKERS, "id" to "item", "user_id" to "user-alice", "name" to "Filter", "category_id" to "cat",
            "reminder_interval_days" to null, "last_completed_at" to null, "created_at" to "2026-01-01T00:00:00Z",
            "sort_order" to 0, "icon_name" to "air", "is_archived" to false,
            "client_updated_at" to "2026-01-01T00:00:00Z", "deleted_at" to null
        )
        repeat(count) { n ->
            server.seed(
                SyncTables.LOGS, "id" to "log-%05d".format(n), "user_id" to "user-alice", "tracker_item_id" to "item",
                "completed_at" to "2026-01-02T00:00:00Z", "notes" to null, "created_at" to "2026-01-02T00:00:00Z",
                "client_updated_at" to "2026-01-02T00:00:00Z", "deleted_at" to null
            )
        }
    }

    @Test
    fun `pulls more rows than one response can hold`() = runBlocking {
        seedLogs(1_203)
        // Many rows sharing one server timestamp must not be split wrongly.
        val table = server.tables.getValue(SyncTables.LOGS)
        val shared = table.getValue("log-00499")["updated_at"]!!
        (400..620).forEach { n ->
            val id = "log-%05d".format(n)
            table[id] = kotlinx.serialization.json.JsonObject(table.getValue(id) + ("updated_at" to shared))
        }
        phone.syncAs(ALICE)
        assertEquals(1_203, phone.repository.getLogCountForTracker("item"))
        assertNull(phone.repository.getItemById("item")!!.reminderIntervalDays)
    }

    @Test
    fun `later pulls start five minutes before the cursor`() = runBlocking {
        seedLogs(3)
        phone.syncAs(ALICE)
        val cursor = phone.dao.getState()!!.cursor!!
        assertEquals(server.now, com.pearsonmedia.lastlogged.data.sync.parseInstant(cursor))

        server.requests.clear()
        phone.syncAs(ALICE)
        val since = server.requests.first { it.url.encodedPath.endsWith(SyncTables.LOGS) }.url.parameters["and"]!!
        assertEquals(server.now.minusSeconds(300), server.sinceOf(since))
    }

    @Test
    fun `a failed push keeps what was pulled but doesn't move the cursor`() = runBlocking {
        seedLogs(3)
        phone.repository.createItem("Mine", null, 30, "checklist")
        server.fault = { if (it.method == HttpMethod.Post) HttpStatusCode.ServiceUnavailable else null }
        val failure = expectSyncFailure(phone, ALICE)

        assertTrue(failure.isTransient)
        assertEquals(3, phone.repository.getLogCountForTracker("item"))
        assertNull(phone.dao.getState()!!.cursor)
        assertNull(phone.dao.getState()!!.lastSyncedAt)
        assertEquals(4, server.upserts(SyncTables.CATEGORIES).size)

        server.fault = { null }
        phone.syncAs(ALICE)
        assertNotNull(phone.dao.getState()!!.cursor)
        assertEquals(0, phone.dao.countUnsynced())
    }

    @Test
    fun `one refused row doesn't block the others and isn't retried until edited`() = runBlocking {
        val good = phone.repository.createItem("Good", null, 30, "checklist")
        val bad = phone.repository.createItem(" ", null, 30, "checklist")
        val report = phone.syncAs(ALICE)

        assertEquals(1, report.rejected)
        assertEquals(listOf(good.id), server.rows(SyncTables.TRACKERS).map { it.text("id") })
        assertEquals(SyncStatus.REJECTED, phone.repository.getItemById(bad.id)!!.syncStatus)
        assertNotNull("a refused row isn't a failed pass", phone.dao.getState()!!.lastSyncedAt)

        server.requests.clear()
        phone.syncAs(ALICE)
        assertEquals(0, server.upserts(SyncTables.TRACKERS).size)

        phone.repository.updateItem(phone.repository.getItemById(bad.id)!!.copy(name = "Fixed"))
        phone.syncAs(ALICE)
        assertEquals(2, server.rows(SyncTables.TRACKERS).size)
    }

    @Test
    fun `fixing a refused tracker sends the history that was refused with it`() = runBlocking {
        val bad = phone.repository.createItem(" ", null, 30, "checklist")
        val log = phone.repository.logCompletion(bad.id)
        phone.syncAs(ALICE)
        // The server has no tracker for it, so it refuses the entry too.
        phone.dao.setLogStatus(log.id, log.updatedAt, SyncStatus.REJECTED)

        phone.repository.updateItem(phone.repository.getItemById(bad.id)!!.copy(name = "Fixed"))
        assertEquals(SyncStatus.PENDING, phone.dao.getLog(log.id)!!.syncStatus)
        phone.syncAs(ALICE)
        assertEquals(listOf(log.id), server.rows(SyncTables.LOGS).map { it.text("id") })
        assertEquals(0, phone.dao.countUnsynced())
    }

    @Test
    fun `an unreadable row is skipped, not fatal`() = runBlocking {
        seedLogs(2)
        val logs = server.tables.getValue(SyncTables.LOGS)
        logs["log-00000"] = kotlinx.serialization.json.JsonObject(
            logs.getValue("log-00000") + ("completed_at" to kotlinx.serialization.json.JsonPrimitive("yesterday"))
        )
        phone.syncAs(ALICE)
        assertEquals(1, phone.repository.getLogCountForTracker("item"))
    }

    @Test
    fun `a phone away longer than tombstones are kept drops rows the server no longer has`() = runBlocking {
        seedLogs(2)
        phone.syncAs(ALICE)
        val mine = phone.repository.createItem("Offline edit", "cat", 30, "checklist")
        server.tables.getValue(SyncTables.LOGS).remove("log-00001")

        // A moment short of 90 days the cursor still works, and says nothing of missing rows.
        phone.clock += 90 * 86_400_000L - 1
        phone.syncAs(ALICE)
        assertEquals(2, phone.repository.getLogCountForTracker("item"))

        phone.clock += 90 * 86_400_000L
        phone.syncAs(ALICE)
        assertEquals(1, phone.repository.getLogCountForTracker("item"))
        assertNotNull(phone.repository.getItemById(mine.id))
    }

    @Test
    fun `unsent work survives a long absence and reaches the server`() = runBlocking {
        val attic = phone.repository.createCategory("Attic", "house.fill", "#1A8A7A")!!
        val gone = phone.repository.createItem("Gone", null, 30, "checklist")
        phone.syncAs(ALICE)
        // Offline: an entry on one tracker, and a new one in a category of its own.
        phone.repository.logCompletion(gone.id)
        val dust = phone.repository.createItem("Dust", attic.id, 30, "checklist")
        phone.repository.logCompletion(dust.id)
        // Both were deleted elsewhere, so long ago that the server has forgotten them.
        server.tables.getValue(SyncTables.TRACKERS).remove(gone.id)
        server.tables.getValue(SyncTables.CATEGORIES).remove(attic.id)

        phone.clock += 91 * 86_400_000L
        assertEquals(0, phone.syncAs(ALICE).rejected)

        assertEquals(listOf("Dust"), phone.repository.getActiveItems().first().map { it.name })
        assertNull(phone.dao.getCategory(attic.id))
        assertNotNull(phone.dao.getCategory(phone.repository.getItemById(dust.id)!!.categoryId!!))
        assertEquals(listOf(dust.id), server.rows(SyncTables.TRACKERS).map { it.text("id") })
        assertEquals(listOf(dust.id), server.rows(SyncTables.LOGS).map { it.text("tracker_item_id") })
        assertEquals(0, phone.dao.countUnsynced())
    }

    // --- Accounts ---

    @Test
    fun `first sign-in merges starter data without duplicates`() = runBlocking {
        val remote = phone.repository.seedDefaultCategories()
        val oil = phone.repository.createItem("Oil Change", remote["Car Care"], 90, "oil_barrel")
        phone.repository.logCompletion(oil.id)
        phone.syncAs(ALICE)

        // The tablet went through onboarding before signing in.
        val local = tablet.repository.seedDefaultCategories()
        tablet.repository.createItem("oil change", local["Car Care"], 90, "oil_barrel")
        val usedStarter = tablet.repository.createItem("Tire Rotation", local["Car Care"], 180, "tire_repair")
        tablet.repository.logCompletion(usedStarter.id)
        val own = tablet.repository.createItem("Roof rack", local["Car Care"], null, "checklist")
        tablet.syncAs(ALICE)
        phone.syncAs(ALICE)
        tablet.syncAs(ALICE)

        assertEquals(remote.size, tablet.repository.getCategoryCount())
        assertEquals(remote.size, server.rows(SyncTables.CATEGORIES).size)
        assertEquals(
            setOf(oil.id, usedStarter.id, own.id),
            tablet.repository.getActiveItems().first().map { it.id }.toSet()
        )
        assertTrue(tablet.repository.getActiveItems().first().all { it.categoryId == remote["Car Care"] })
        assertSameData()
    }

    @Test
    fun `an unused starter tracker is kept if the account has none like it`() = runBlocking {
        val categories = phone.repository.seedDefaultCategories()
        phone.repository.createItem("Oil Change", categories["Car Care"], 90, "oil_barrel")
        phone.syncAs(ALICE)
        assertEquals(1, server.rows(SyncTables.TRACKERS).size)
    }

    @Test
    fun `another account never receives the previous one's rows`() = runBlocking {
        phone.repository.createItem("Alice's", null, 30, "checklist")
        phone.syncAs(ALICE)
        phone.clock += 1_000
        // Still pending when Alice's session ends and Bob signs in.
        phone.repository.createItem("Alice's offline one", null, 30, "checklist")
        phone.syncAs(BOB)

        assertTrue(server.rows(SyncTables.TRACKERS).none { it.text("user_id") == "user-bob" })
        assertTrue(phone.repository.getActiveItems().first().isEmpty())
        assertEquals(BOB, phone.dao.getState()!!.ownerAuthId)
        assertEquals("user-bob", phone.dao.getState()!!.remoteUserId)
        assertTrue("Bob can file trackers", phone.repository.getCategoryCount() > 0)
    }

    @Test
    fun `anonymous data is adopted by the first account`() = runBlocking {
        phone.repository.createItem("Mine", null, 30, "checklist")
        phone.syncAs(BOB)
        assertEquals("user-bob", server.rows(SyncTables.TRACKERS).single().text("user_id"))
    }

    @Test
    fun `a missing profile fails the pass and is looked up again`() = runBlocking {
        server.profiles.remove(ALICE)
        phone.repository.createItem("Mine", null, 30, "checklist")
        assertEquals(404, expectSyncFailure(phone, ALICE).status)
        server.profiles[ALICE] = "user-alice"
        phone.syncAs(ALICE)
        assertEquals(1, server.rows(SyncTables.TRACKERS).size)
    }

    @Test
    fun `clearing all data on a signed-in phone clears the account too`() = runBlocking {
        val item = phone.repository.createItem("Mine", null, 30, "checklist")
        phone.repository.logCompletion(item.id)
        phone.syncAs(ALICE)
        tablet.syncAs(ALICE)
        phone.clock += 1_000
        phone.repository.clearAllData()
        phone.syncAs(ALICE)
        tablet.syncAs(ALICE)
        assertTrue(tablet.repository.getActiveItems().first().isEmpty())
        assertTrue(phone.repository.getActiveItems().first().isEmpty())
        assertEquals(6, phone.repository.getCategoryCount())
    }
}
