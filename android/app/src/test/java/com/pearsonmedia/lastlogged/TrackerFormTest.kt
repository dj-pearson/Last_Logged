package com.pearsonmedia.lastlogged

import android.os.Bundle
import android.os.Parcel
import androidx.lifecycle.SavedStateHandle
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.pearsonmedia.lastlogged.ui.home.SaveState
import com.pearsonmedia.lastlogged.ui.home.TrackerForm
import com.pearsonmedia.lastlogged.util.ReminderUnit
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.setMain
import kotlinx.coroutines.withTimeout
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

@OptIn(ExperimentalCoroutinesApi::class)
@RunWith(AndroidJUnit4::class)
class TrackerFormTest {

    private lateinit var app: AppFixture

    @Before
    fun setUp() {
        Dispatchers.setMain(UnconfinedTestDispatcher())
        app = AppFixture()
    }

    @After
    fun tearDown() {
        app.close()
        Dispatchers.resetMain()
    }

    private suspend fun <T> Flow<T>.await(match: (T) -> Boolean): T = withTimeout(5_000) { first(match) }

    @Test
    fun `editing the name changes nothing else`() = runBlocking {
        val before = app.seedHousehold().getValue("Haircut")
        val viewModel = app.form(before.id)
        val form = viewModel.form.await { it != null }!!
        assertEquals(
            TrackerForm("Haircut", before.categoryId, "scissors", remind = true, every = "6", unit = ReminderUnit.WEEKS),
            form
        )
        assertFalse(viewModel.hasChanges)
        viewModel.update { it.copy(name = "Trim") }
        assertTrue(viewModel.hasChanges)
        viewModel.save()
        viewModel.saveState.await { it == SaveState.SAVED }
        val after = app.repository.getItemById(before.id)!!
        assertEquals(before.copy(name = "Trim", updatedAt = after.updatedAt, syncStatus = after.syncStatus), after)
    }

    @Test
    fun `turning the reminder off clears it, and on again keeps the interval`() = runBlocking {
        val item = app.seedHousehold().getValue("Haircut")
        app.form(item.id).run {
            form.await { it != null }
            update { it.copy(remind = false) }
            save()
            saveState.await { it == SaveState.SAVED }
        }
        assertNull(app.repository.getItemById(item.id)!!.reminderIntervalDays)
        val reopened = app.form(item.id).form.await { it != null }!!
        assertFalse(reopened.remind)
        assertTrue(reopened.isValid)
    }

    @Test
    fun `typed text survives the process being killed`() = runBlocking {
        val id = app.seedHousehold().getValue("Haircut").id
        val state = SavedStateHandle(mapOf("trackerId" to id))
        val viewModel = app.form(state = state)
        viewModel.form.await { it != null }
        viewModel.update { it.copy(name = "Half typ", every = "") }

        // What Android does: the saved state goes through a Parcel to another process.
        val parcel = Parcel.obtain()
        parcel.writeBundle(state.savedStateProvider().saveState())
        parcel.setDataPosition(0)
        val restored = parcel.readBundle(javaClass.classLoader)
        parcel.recycle()
        val again = app.form(state = SavedStateHandle.createHandle(restored, null as Bundle?))
        assertEquals("Half typ", again.form.value!!.name)
        assertEquals("", again.form.value!!.every)
        assertTrue("it still knows what was there before", again.hasChanges)
        assertTrue(again.isEditing)
    }

    @Test
    fun `a new tracker starts with a category and needs a name`() = runBlocking {
        val viewModel = app.form()
        val form = viewModel.form.await { it != null }!!
        assertEquals(app.repository.getAllCategories().first().first().id, form.categoryId)
        assertFalse(form.isValid)
        viewModel.save()
        assertEquals(SaveState.EDITING, viewModel.saveState.value)
        viewModel.update { it.copy(name = "  Mow  ", every = "2", unit = ReminderUnit.WEEKS, iconName = "leaf.fill") }
        viewModel.save()
        viewModel.saveState.await { it == SaveState.SAVED }
        val saved = app.repository.getActiveItems().first().single()
        assertEquals(listOf("Mow", 14, "leaf.fill"), listOf(saved.name, saved.reminderIntervalDays, saved.iconName))
    }

    @Test
    fun `intervals are read in the largest unit that fits and stay within the server's limits`() {
        assertEquals(ReminderUnit.DAYS, ReminderUnit.of(10))
        assertEquals(ReminderUnit.WEEKS, ReminderUnit.of(14))
        assertEquals(ReminderUnit.MONTHS, ReminderUnit.of(90))
        assertEquals(ReminderUnit.YEARS, ReminderUnit.of(730))
        fun days(every: String, unit: ReminderUnit) = TrackerForm(every = every, unit = unit).intervalDays
        assertEquals(3650, days("3650", ReminderUnit.DAYS))
        assertNull(days("3651", ReminderUnit.DAYS))
        assertNull(days("0", ReminderUnit.DAYS))
        assertNull(days("", ReminderUnit.DAYS))
        assertNull(days("122", ReminderUnit.MONTHS))
        assertEquals(3650, days("10", ReminderUnit.YEARS))
        assertNull(days("11", ReminderUnit.YEARS))
        assertNull(days("99999999999999999999", ReminderUnit.MONTHS))
        // Times seven it wraps round to 5 in 64 bits.
        assertNull(days("2635249153387078803", ReminderUnit.WEEKS))
    }

    @Test
    fun `a tracker deleted meanwhile is missing, and a failed save is reported`() = runBlocking {
        assertTrue(app.form("gone").isMissing.await { it })
        val viewModel = app.form()
        viewModel.form.await { it != null }
        viewModel.update { it.copy(name = "Mow") }
        app.db.close()
        viewModel.save()
        viewModel.saveState.await { it == SaveState.FAILED }
        assertEquals("database", app.captured.single().first)
        viewModel.update { it.copy(name = "Mow it") }
        assertEquals("typing clears the error", SaveState.EDITING, viewModel.saveState.value)
    }

    @Test
    fun `the form opens after another device removed every category`() = runBlocking {
        app.db.syncDao().deleteAllCategories()
        val form = app.form().form.await { it != null }!!
        assertNotNull(app.repository.getCategoryById(form.categoryId!!))
    }
}
