package com.pearsonmedia.lastlogged.service

import com.pearsonmedia.lastlogged.data.local.dao.SyncDao
import com.pearsonmedia.lastlogged.data.local.entity.SyncState
import com.pearsonmedia.lastlogged.data.local.entity.SyncStatus
import com.pearsonmedia.lastlogged.data.sync.SyncEngine
import com.pearsonmedia.lastlogged.data.sync.SyncException
import com.pearsonmedia.lastlogged.data.sync.SyncReport
import io.mockk.coEvery
import io.mockk.coVerify
import io.mockk.every
import io.mockk.mockk
import io.mockk.verify
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.async
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class SyncServiceTest {

    private val signedIn = AuthState.SignedIn("alice", "alice@example.com")
    private val auth = FakeAuth(signedIn)
    private val online = MutableStateFlow(true)
    private val state = MutableStateFlow<SyncState?>(SyncState(ownerAuthId = "alice"))
    private val pending = MutableStateFlow(0)
    private val work = mockk<SyncWorkScheduler>(relaxed = true)
    private val widget = mockk<WidgetUpdater>(relaxed = true)
    private val dao = mockk<SyncDao>(relaxed = true) {
        every { observeState() } returns state
        every { observeCount(SyncStatus.PENDING) } returns pending
        every { observeCount(SyncStatus.REJECTED) } returns MutableStateFlow(0)
        coEvery { getState() } answers { state.value }
    }
    private val engine = mockk<SyncEngine> {
        coEvery { sync(any()) } returns SyncReport(pulled = 0, pushed = 0, rejected = 0)
    }

    private val profilesSentFor = mutableListOf<String>()
    private val captured = mutableListOf<Pair<String, Throwable>>()

    private fun TestScope.service() = SyncService(
        engine, dao, auth, mockk { every { isConnected } returns online }, work, widget, backgroundScope,
        ErrorReporter { e, where -> captured += where to e }, { profilesSentFor += it }
    ).also { runCurrent() }

    private fun passes(n: Int) = coVerify(exactly = n) { engine.sync("alice") }

    @Test
    fun `a burst of edits becomes one pass, two seconds after the last`() = runTest {
        val service = service()
        repeat(5) {
            service.onLocalChange()
            advanceTimeBy(1_000)
        }
        runCurrent()
        passes(0)
        advanceTimeBy(1_001)
        passes(1)
        verify(exactly = 5) { work.scheduleFlush() }
    }

    @Test
    fun `an account counts as read after one good pass`() = runTest {
        val service = service()
        // Never synced: a pass that can't run or fails leaves it unread.
        online.value = false
        assertFalse(service.hasReadAccount())
        online.value = true
        coEvery { engine.sync(any()) } throws SyncException(503, null, "")
        assertFalse(service.hasReadAccount())
        coEvery { engine.sync(any()) } returns SyncReport(pulled = 1, pushed = 0, rejected = 0)
        assertTrue(service.hasReadAccount())

        // Synced before: no pass needed, not even once the session has ended.
        state.value = SyncState(ownerAuthId = "alice", lastSyncedAt = 1)
        online.value = false
        assertTrue(service.hasReadAccount())
        auth.authState.value = AuthState.SignedOut
        assertTrue(service.hasReadAccount())

        // Someone else has signed in since, or nobody has an account.
        auth.authState.value = AuthState.SignedIn("bob", null)
        assertFalse(service.hasReadAccount())
        auth.authState.value = AuthState.SignedOut
        state.value = null
        assertTrue(service.hasReadAccount())
        state.value = SyncState(ownerAuthId = "alice")
        assertFalse(service.hasReadAccount())
    }

    @Test
    fun `reminder settings go with every pass that works`() = runTest {
        val service = service()
        service.syncNow()
        assertEquals(listOf("alice"), profilesSentFor)
        coEvery { engine.sync(any()) } throws SyncException(503, null, "")
        service.syncNow()
        assertEquals("not when the server is unreachable", 1, profilesSentFor.size)
    }

    @Test
    fun `edits without an account schedule nothing`() = runTest {
        state.value = null
        service().onLocalChange()
        advanceTimeBy(5_000)
        passes(0)
        verify(exactly = 0) { work.scheduleFlush() }
    }

    @Test
    fun `an edit during a pass doesn't cancel it and gets its own`() = runTest {
        val gate = CompletableDeferred<Unit>()
        var finished = 0
        coEvery { engine.sync(any()) } coAnswers { gate.await(); finished++; SyncReport(0, 0, 0) }
        val service = service()
        service.syncOnForeground()
        runCurrent()
        assertTrue(service.uiState.value.isSyncing)
        service.onLocalChange()
        advanceTimeBy(3_000)
        assertEquals(0, finished)
        gate.complete(Unit)
        runCurrent()
        assertEquals(2, finished)
        assertFalse(service.uiState.value.isSyncing)
    }

    @Test
    fun `signed out and offline are states, not errors`() = runTest {
        val service = service()
        online.value = false
        assertEquals(SyncOutcome.Offline, service.syncNow())
        runCurrent()
        assertTrue(service.uiState.value.isOffline)
        assertNull(service.uiState.value.problem)

        online.value = true
        auth.authState.value = AuthState.SignedOut
        assertEquals(SyncOutcome.NoSession, service.syncNow())
        assertNull(service.uiState.value.problem)
        passes(0)
    }

    @Test
    fun `coming back online syncs`() = runTest {
        online.value = false
        service()
        online.value = true
        advanceTimeBy(SyncService.DEBOUNCE_MS + 1)
        passes(1)
    }

    @Test
    fun `an expired token is refreshed once and the pass repeated`() = runTest {
        coEvery { engine.sync(any()) } throws SyncException(401, "PGRST301", "") andThen SyncReport(0, 0, 0)
        assertEquals(SyncOutcome.Success, service().syncNow())
        assertEquals(1, auth.refreshes)
        passes(2)
    }

    @Test
    fun `a session that can't be refreshed shows as expired and stops syncing`() = runTest {
        coEvery { engine.sync(any()) } throws SyncException(401, "PGRST301", "")
        auth.refreshResult = RefreshResult.EXPIRED
        val service = service()
        assertEquals(SyncOutcome.NoSession, service.syncNow())
        runCurrent()
        assertTrue(service.uiState.value.sessionExpired)
        assertNull(service.uiState.value.problem)

        service.syncNow()
        passes(1)
    }

    @Test
    fun `losing the network while refreshing keeps the session`() = runTest {
        coEvery { engine.sync(any()) } throws SyncException(401, null, "")
        auth.refreshResult = RefreshResult.UNREACHABLE
        val service = service()
        assertEquals(SyncOutcome.Failed(SyncProblem.NO_RESPONSE, true), service.syncNow())
        runCurrent()
        assertFalse(service.uiState.value.sessionExpired)
    }

    @Test
    fun `a server that keeps saying 401 isn't an endless loop`() = runTest {
        coEvery { engine.sync(any()) } throws SyncException(401, null, "")
        assertEquals(SyncOutcome.Failed(SyncProblem.SERVER, false), service().syncNow())
        assertEquals(1, auth.refreshes)
        passes(2)
    }

    @Test
    fun `a failure is shown until the next pass works`() = runTest {
        coEvery { engine.sync(any()) } throws SyncException(503, null, "") andThen SyncReport(3, 0, 0)
        val service = service()
        service.syncNow()
        runCurrent()
        assertEquals(SyncProblem.SERVER, service.uiState.value.problem)
        service.retry()
        runCurrent()
        assertNull(service.uiState.value.problem)
        coVerify { dao.requeueItems(false) }
        coVerify(exactly = 1) { widget.refresh() }
    }

    @Test
    fun `an unexpected exception ends the pass cleanly`() = runTest {
        coEvery { engine.sync(any()) } throws IllegalStateException("bug")
        val service = service()
        assertEquals(SyncOutcome.Failed(SyncProblem.SERVER, false), service.syncNow())
        runCurrent()
        assertFalse(service.uiState.value.isSyncing)
        assertEquals("sync", captured.single().first)
    }

    @Test
    fun `refused requests are reported, a busy or missing server isn't`() = runTest {
        val service = service()
        for (status in listOf(503, null)) {
            coEvery { engine.sync(any()) } throws SyncException(status, null, "")
            service.syncNow()
        }
        assertTrue(captured.isEmpty())
        coEvery { engine.sync(any()) } throws SyncException(400, "23514", "")
        service.syncNow()
        assertEquals("sync", captured.single().first)
    }

    @Test
    fun `the background flush waits for the session to load`() = runTest {
        auth.authState.value = AuthState.Loading
        val service = service()
        val result = async { service.flush() }
        runCurrent()
        passes(0)
        auth.authState.value = signedIn
        assertEquals(SyncOutcome.Success, result.await())
    }
}
