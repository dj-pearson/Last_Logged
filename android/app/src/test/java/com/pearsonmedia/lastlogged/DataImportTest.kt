package com.pearsonmedia.lastlogged

import android.net.Uri
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.pearsonmedia.lastlogged.data.local.entity.SyncStatus
import com.pearsonmedia.lastlogged.data.repository.ImportReport
import com.pearsonmedia.lastlogged.data.repository.TrackerRepository
import com.pearsonmedia.lastlogged.data.sync.parseTimestamp
import com.pearsonmedia.lastlogged.service.FreeTierLimits
import com.pearsonmedia.lastlogged.sync.FakeSupabase
import com.pearsonmedia.lastlogged.data.sync.SyncTables
import com.pearsonmedia.lastlogged.sync.TestPhone
import com.pearsonmedia.lastlogged.sync.text
import com.pearsonmedia.lastlogged.ui.settings.SettingsUiState
import com.pearsonmedia.lastlogged.ui.settings.SettingsViewModel
import com.pearsonmedia.lastlogged.util.DataExporter
import com.pearsonmedia.lastlogged.util.ExportDocument
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.setMain
import kotlinx.coroutines.withTimeout
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

/** The same cases as BackupTests.swift, by the rules in docs/data-file.md. */
@OptIn(ExperimentalCoroutinesApi::class)
@RunWith(AndroidJUnit4::class)
class DataImportTest {

    private val app = AppFixture()
    private val sample = repoFile("LastLoggedTests/data-file-sample.json").readText()

    @Before
    fun setUp() = Dispatchers.setMain(UnconfinedTestDispatcher())

    @After
    fun tearDown() {
        Dispatchers.resetMain()
        app.close()
    }

    private suspend fun export(repository: TrackerRepository): String {
        val (categories, items, logs) = repository.exportSnapshot()
        return DataExporter.buildExportJson(categories, items, logs, app.now)
    }

    private suspend fun document(repository: TrackerRepository) = ExportDocument.read(export(repository))

    private suspend fun TrackerRepository.names() = exportSnapshot().second.map { it.name }.sorted()

    private suspend fun fill(phone: TestPhone) {
        phone.repository.seedDefaultCategories()
        val category = phone.repository.exportSnapshot().first.first().id
        val oil = phone.repository.createItem("Oil Change", category, 90, "oilcan.fill")
        phone.repository.createItem("Haircut", category, null, "scissors")
        val day = AppFixture.DAY
        phone.repository.logCompletionAt(oil.id, phone.clock - 100 * day)
        val last = phone.repository.logCompletionAt(oil.id, phone.clock - 10 * day)
        phone.repository.updateLog(last.id, last.completedAt, "a \"note\", =1+1")
    }

    @Test
    fun `the file iOS writes comes in and goes out unchanged`() = runBlocking {
        val before = ExportDocument.read(sample)
        assertEquals(ImportReport(trackers = 3, logs = 3), app.repository.importData(before))
        val after = document(app.repository)
        assertEquals("Home Maintenance was here already", 7, after.categories.size)
        assertEquals("Balcony", after.categories.maxByOrNull { it.sortOrder }!!.name)
        assertEquals(before.completionLogs.toSet(), after.completionLogs.toSet())
        val category = after.categories.associate { it.id to it.name }
        val categoryBefore = before.categories.associate { it.id to it.name }
        for (old in before.trackerItems) {
            val new = after.trackerItems.single { it.id == old.id }
            assertEquals(old.copy(categoryId = new.categoryId, updatedAt = new.updatedAt), new)
            assertEquals(categoryBefore.getValue(old.categoryId), category.getValue(new.categoryId))
        }
        val hvac = app.repository.getItemById("0b6f0f5a-1c1e-4b52-9a43-2f1d5a7c0101")!!
        assertEquals(parseTimestamp("2026-06-12T17:45:00.250Z"), hvac.lastCompletedAt)
        assertEquals("so it syncs", SyncStatus.PENDING, hvac.syncStatus)
        assertEquals("a second time adds nothing", ImportReport(), app.repository.importData(before))
    }

    @Test
    fun `a fresh phone gets everything back once`() = runBlocking {
        val old = TestPhone(FakeSupabase())
        fill(old)
        val document = document(old.repository)
        assertEquals(ImportReport(trackers = 2, logs = 2), app.repository.importData(document))
        assertEquals(listOf("Haircut", "Oil Change"), app.repository.names())
        val (categories, items, logs) = app.repository.exportSnapshot()
        assertEquals("the starter categories are the same ones, by name", 6, categories.size)
        val oil = items.single { it.name == "Oil Change" }
        assertEquals(90, oil.reminderIntervalDays)
        assertEquals(logs.maxOf { it.completedAt }, oil.lastCompletedAt)
        assertEquals("a \"note\", =1+1", logs.maxByOrNull { it.completedAt }!!.notes)
        assertEquals(ImportReport(), app.repository.importData(document))
        assertEquals(2, app.repository.exportSnapshot().third.size)
    }

    @Test
    fun `a tracker whose category isn't in the file goes to the first one`() = runBlocking {
        val (categories) = app.repository.apply { seedDefaultCategories() }.exportSnapshot()
        // Last becomes first.
        app.repository.reorderCategories(categories.sortedByDescending { it.sortOrder }.map { it.id })
        val document = ExportDocument.read(sample)
        app.repository.importData(document.copy(categories = emptyList()))
        assertEquals(
            setOf(categories.maxByOrNull { it.sortOrder }!!.id),
            app.repository.exportSnapshot().second.map { it.categoryId }.toSet()
        )
    }

    @Test
    fun `an account gets ids of its own, the same ones each time`() = runBlocking {
        // The example in docs/data-file.md.
        assertEquals(
            "7c5f8634-f5be-8014-b68c-a8399dbb477b",
            ExportDocument.importedId("0B6F0F5A-1c1e-4b52-9a43-2f1d5a7c0101", "11111111-2222-4333-8444-555555555555")
        )
        val alice = "11111111-2222-4333-8444-555555555555"
        val server = FakeSupabase().apply { profiles[alice] = "user-alice" }
        val phone = TestPhone(server, clock = app.now)
        phone.syncAs(alice)
        val document = ExportDocument.read(sample)
        assertEquals(3, phone.repository.importData(document).trackers)
        phone.syncAs(alice)
        val sent = server.rows(SyncTables.TRACKERS).map { it.text("id") }
        assertEquals(document.trackerItems.map { ExportDocument.importedId(it.id, alice) }.toSet(), sent.toSet())
        assertEquals(3, server.rows(SyncTables.LOGS).size)
        assertEquals(ImportReport(), phone.repository.importData(document))
        assertEquals(0, phone.dao.countUnsynced())
    }

    @Test
    fun `a deleted tracker comes back and a newer edit stays`() = runBlocking {
        val alice = "alice"
        val phone = TestPhone(FakeSupabase().apply { profiles[alice] = "user-alice" })
        fill(phone)
        phone.syncAs(alice)
        val document = document(phone.repository)
        val items = phone.repository.exportSnapshot().second
        phone.clock += 1_000
        phone.repository.deleteItem(items.single { it.name == "Oil Change" }.id)
        phone.repository.updateItem(items.single { it.name == "Haircut" }.copy(name = "Trim"))
        assertEquals(ImportReport(trackers = 1, logs = 2), phone.repository.importData(document))
        assertEquals(listOf("Oil Change", "Trim"), phone.repository.names())
        val oil = phone.repository.exportSnapshot().second.single { it.name == "Oil Change" }
        assertEquals("the same row", items.single { it.name == "Oil Change" }.id, oil.id)
        assertEquals(phone.clock - 1_000 - 10 * AppFixture.DAY, oil.lastCompletedAt)
    }

    @Test
    fun `a newer edit in the file wins, and isn't counted`() = runBlocking {
        val document = ExportDocument.read(sample)
        app.repository.importData(document)
        val edited = document.copy(
            trackerItems = document.trackerItems.map { it.copy(name = it.name + " 2", updatedAt = app.now + AppFixture.DAY * 9_999) }
        )
        assertEquals(ImportReport(), app.repository.importData(edited))
        assertTrue(app.repository.names().all { it.endsWith(" 2") })
    }

    @Test
    fun `the free plan keeps its limit`() = runBlocking {
        repeat(FreeTierLimits.MAX_TRACKERS - 1) { app.repository.createItem("Mine $it", null, 30, "fan.fill") }
        val other = TestPhone(FakeSupabase())
        repeat(3) { other.repository.createItem("Theirs $it", null, 30, "fan.fill") }
        val file = file(export(other.repository))

        val settings = app.settings()
        settings.openImport(file)
        assertEquals(3, settings.await { it.importPrompt != null }.importPrompt!!.trackers)
        assertEquals("nothing before a yes", 4, app.repository.getActiveItemCount())
        settings.confirmImport()
        assertEquals(
            "Added 3 trackers and 0 history entries. The free plan had no room for 2 trackers, so they're in the archive.",
            settings.await { it.notice != null }.notice
        )
        assertEquals(FreeTierLimits.MAX_TRACKERS, app.repository.getActiveItemCount())
        assertEquals(7, app.repository.exportSnapshot().second.size)

        settings.dismissNotice()
        settings.openImport(file)
        settings.await { it.importPrompt != null }
        settings.confirmImport()
        assertEquals("Everything in this file was here already.", settings.await { it.notice != null }.notice)
    }

    @Test
    fun `files that aren't ours change nothing and say why`() = runBlocking {
        val settings = app.settings()
        suspend fun problem(text: String): String {
            settings.openImport(file(text))
            return settings.await { it.error != null }.error!!.also { settings.dismissError() }
        }
        val junk = listOf(
            "", "{}", "[]", "not json", "\u0000\u0001",
            """{"schemaVersion":1,"categories":[],"trackerItems":[{"id":"x"}],"completionLogs":[]}""",
            sample.replace("\"categoryId\": \"0b6f0f5a-1c1e-4b52-9a43-2f1d5a7c0002\",", ""),
            sample.replace("2026-03-10T08:00:00.000Z", "yesterday"),
            sample.replace("0b6f0f5a-1c1e-4b52-9a43-2f1d5a7c0203", "log-3")
        )
        for (text in junk) {
            assertEquals(text, "This isn't a Last Logged export, or it's damaged. Nothing was changed.", problem(text))
        }
        assertEquals(
            "This file was made by a newer version of Last Logged. Update the app, then try again.",
            problem("""{"schemaVersion":2,"stuff":{}}""")
        )
        settings.openImport(Uri.fromFile(File(app.context.cacheDir, "gone.json")))
        assertEquals("Couldn't open that file. Nothing was changed.", settings.await { it.error != null }.error)
        assertNull(settings.uiState.value.importPrompt)
        assertTrue(app.repository.names().isEmpty())
        assertTrue("a bad file isn't a bug", app.captured.isEmpty())
    }

    @Test
    fun `a file from the server, with values this app wouldn't write`() = runBlocking {
        val text = """
            {"schemaVersion":1,"exportedAt":"2026-05-01T08:00:00.000Z","platform":"server","profile":{"id":"1"},
             "categories":[{"id":"6F1C1F4E-0000-4000-8000-000000000001","name":"garden","iconName":"leaf.fill","colorHex":"oops","sortOrder":0,"isDefault":false}],
             "trackerItems":[
              {"id":"6f1c1f4e-0000-4000-8000-000000000002","name":" Prune roses ","categoryId":"6f1c1f4e-0000-4000-8000-000000000001",
               "iconName":"","sortOrder":0,"isArchived":false,"createdAt":"2025-01-01T00:00:00+00:00","reminderIntervalDays":99999,
               "lastCompletedAt":"2020-01-01T00:00:00.000Z"},
              {"id":"6f1c1f4e-0000-4000-8000-000000000005","name":"  ","categoryId":"6f1c1f4e-0000-4000-8000-000000000001",
               "iconName":"leaf.fill","sortOrder":1,"isArchived":false,"createdAt":"2025-01-01T00:00:00Z","reminderIntervalDays":0}],
             "completionLogs":[
              {"id":"6f1c1f4e-0000-4000-8000-000000000003","trackerItemId":"6f1c1f4e-0000-4000-8000-000000000002","completedAt":"2026-04-01T12:00:00.123456+02:00","notes":null},
              {"id":"6f1c1f4e-0000-4000-8000-000000000006","trackerItemId":"6f1c1f4e-0000-4000-8000-000000000005","completedAt":"2026-04-01T10:00:00Z"},
              {"id":"6f1c1f4e-0000-4000-8000-000000000004","trackerItemId":"6f1c1f4e-0000-4000-8000-00000000ffff","completedAt":"2026-04-01T10:00:00Z"}],
             "devices":[]}
        """
        assertEquals(ImportReport(trackers = 1, logs = 1), app.repository.importData(ExportDocument.read(text)))
        val (categories, items, logs) = app.repository.exportSnapshot()
        val item = items.single()
        assertEquals("Prune roses", item.name)
        assertEquals(3650, item.reminderIntervalDays)
        assertEquals("checkmark.circle", item.iconName)
        assertEquals(parseTimestamp("2026-04-01T10:00:00.123Z"), item.lastCompletedAt)
        assertEquals("#1A8A7A", categories.single { it.name == "garden" }.colorHex)
        assertEquals(1, logs.size)
    }

    @Test
    fun `an export never leaves a tracker without a category`() = runBlocking {
        val item = app.repository.createItem("Old", null, 30, "fan.fill")
        app.db.syncDao().upsertItems(listOf(app.repository.getItemById(item.id)!!.copy(categoryId = null)))
        val document = document(app.repository)
        assertTrue(document.trackerItems.single().categoryId in document.categories.map { it.id })
    }

    private var files = 0

    private fun file(text: String): Uri =
        Uri.fromFile(File(app.context.cacheDir, "import-${files++}.json").apply { writeText(text) })

    private suspend fun SettingsViewModel.await(condition: (SettingsUiState) -> Boolean): SettingsUiState =
        withTimeout(10_000) { uiState.first(condition) }
}
