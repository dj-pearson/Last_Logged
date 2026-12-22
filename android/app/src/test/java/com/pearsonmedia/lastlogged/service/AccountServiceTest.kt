package com.pearsonmedia.lastlogged.service

import android.content.Context
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.pearsonmedia.lastlogged.data.sync.RetryPolicy
import com.pearsonmedia.lastlogged.data.sync.SyncEngine
import com.pearsonmedia.lastlogged.data.sync.SyncTables
import com.pearsonmedia.lastlogged.data.repository.TrackerRepository
import com.pearsonmedia.lastlogged.sync.FakeSupabase
import com.pearsonmedia.lastlogged.sync.inMemoryDatabase
import com.pearsonmedia.lastlogged.sync.text
import com.pearsonmedia.lastlogged.util.DataExporter
import io.ktor.client.engine.mock.MockEngine
import io.ktor.client.engine.mock.respond
import io.ktor.client.request.HttpRequestData
import io.ktor.http.HttpMethod
import io.ktor.http.HttpStatusCode
import io.mockk.coEvery
import io.mockk.coVerify
import io.mockk.coVerifyOrder
import io.mockk.every
import io.mockk.mockk
import io.mockk.verify
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.cancel
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.withTimeout
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.io.IOException

private const val ALICE = "alice"
private const val BOB = "bob"

/** Real database, sync and HTTP clients; only the session, store and Firebase are faked. */
@RunWith(AndroidJUnit4::class)
class AccountServiceTest {

    private val server = FakeSupabase().apply {
        profiles[ALICE] = "user-alice"
        profiles[BOB] = "user-bob"
        currentAuthId = ALICE
    }
    private val context = ApplicationProvider.getApplicationContext<Context>()
    private val export = File(DataExporter.directory(context).apply { mkdirs() }, "export.json").apply { writeText("{}") }
    private val db = inMemoryDatabase()
    private val auth = FakeAuth(AuthState.SignedIn(ALICE, null))
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private val push = mockk<PushTokenService>(relaxed = true)
    private val revenueCat = mockk<RevenueCatService>(relaxed = true)
    private val notifications = mockk<NotificationService>(relaxed = true)
    private val analytics = mockk<AnalyticsService>(relaxed = true)
    private val storage = mockk<SecureStorageService>(relaxed = true)
    private val widget = mockk<WidgetUpdater>(relaxed = true)
    private val repository = TrackerRepository(db, widget, { true }) {}

    private val deletions = mutableListOf<HttpRequestData>()
    private var deletionReplies = ArrayDeque<HttpStatusCode?>()

    private val engine = SyncEngine(db, server.remote, RetryPolicy { })
    private val sync = SyncService(
        engine, db.syncDao(), auth, mockk { every { isConnected } returns MutableStateFlow(true) },
        mockk(relaxed = true), widget, scope
    )

    private fun account(baseUrl: String = "https://edge.example.com/") = AccountService(
        auth, db, engine, sync,
        EdgeFunctionsClient(baseUrl, MockEngine { request ->
            deletions += request
            respond("", deletionReplies.removeFirst() ?: throw IOException("no route"))
        }),
        push, revenueCat, notifications, analytics, storage, widget, context, scope
    )

    @After
    fun close() {
        scope.cancel()
        db.close()
    }

    private suspend fun assertNothingLeft() {
        assertTrue(db.syncDao().getAllItems().isEmpty())
        assertTrue(db.syncDao().getAllLogs().isEmpty())
        assertNull(db.syncDao().getState())
        assertEquals(6, repository.getCategoryCount())
        assertFalse("the exported copy goes too", export.exists())
        verify { storage.remove(ReminderProfileService.KEY_SENT) }
        verify { revenueCat.onSignOut() }
        verify { notifications.cancelAllNotifications() }
        assertEquals(AuthState.SignedOut, auth.authState.value)
    }

    // --- Sign-out ---

    @Test
    fun `sign-out uploads first, then clears the phone`() = runBlocking {
        repository.createItem("Filter", null, 90, "air")
        assertEquals(SignOutResult.SignedOut, account().signOut())
        assertEquals("Filter", server.rows(SyncTables.TRACKERS).single().text("name"))
        coVerify { push.unregister() }
        assertNothingLeft()
    }

    @Test
    fun `sign-out stops when changes can't be uploaded, unless told to go on`() = runBlocking {
        val item = repository.createItem("Filter", null, 90, "air")
        server.fault = { if (it.method == HttpMethod.Post) HttpStatusCode.ServiceUnavailable else null }
        val account = account()

        // The tracker and its category.
        assertEquals(SignOutResult.UnsyncedChanges(2), account.signOut())
        assertNotNull(repository.getItemById(item.id))
        assertTrue(auth.authState.value is AuthState.SignedIn)
        coVerify(exactly = 0) { push.unregister() }

        assertEquals(SignOutResult.SignedOut, account.signOut(discardUnsynced = true))
        assertNothingLeft()
    }

    @Test
    fun `the next account sees none of the last one's data`() = runBlocking {
        repository.createItem("Alice's", null, 90, "air")
        account().signOut()
        server.currentAuthId = BOB
        auth.authState.value = AuthState.SignedIn(BOB, null)
        assertEquals(SyncOutcome.Success, sync.syncNow())
        assertTrue(repository.getActiveItems().first().isEmpty())
        assertTrue(server.rows(SyncTables.TRACKERS).none { it.text("user_id") == "user-bob" })
    }

    @Test
    fun `an ended session with unsynced changes is reported before the next sign-in`() = runBlocking {
        val account = account()
        repository.createItem("Filter", null, 90, "air")
        sync.syncNow()
        assertEquals(0, account.unsyncedChangesAtRisk())
        repository.createItem("Later", null, 90, "air")
        auth.authState.value = AuthState.SignedOut
        assertEquals(1, account.unsyncedChangesAtRisk())
    }

    @Test
    fun `another account signing in after an ended session doesn't find the last export`() = runBlocking {
        repository.createItem("Alice's", null, 90, "air")
        sync.syncNow()
        auth.authState.value = AuthState.SignedIn(ALICE, null)
        account().start()
        coVerify(timeout = 2_000) { push.register() }
        assertTrue("the same account keeps it", export.exists())

        auth.authState.value = AuthState.SignedOut
        verify(timeout = 2_000) { analytics.identify(null) }
        server.currentAuthId = BOB
        auth.authState.value = AuthState.SignedIn(BOB, null)
        verify(timeout = 2_000) { revenueCat.identifyUser(BOB) }
        assertFalse(export.exists())
    }

    // --- Sign-in ---

    @Test
    fun `a session identifies the user everywhere once`() = runBlocking {
        auth.authState.value = AuthState.Loading
        account().start()
        auth.authState.value = AuthState.SignedIn(ALICE, null)
        db.syncDao().observeState().first { it?.lastSyncedAt != null }
        auth.authState.value = AuthState.SignedIn(ALICE, "alice@example.com")
        verify(timeout = 2_000, exactly = 1) { revenueCat.identifyUser(ALICE) }
        verify { analytics.identify(ALICE) }
        coVerify(timeout = 2_000) { push.register() }
        assertEquals(listOf(ALICE), auth.termsSubmittedFor)
    }

    // --- Deletion ---

    @Test
    fun `deletion clears the phone after the server confirms`() = runBlocking {
        repository.createItem("Filter", null, 90, "air")
        deletionReplies += HttpStatusCode.OK
        assertEquals(DeleteAccountResult.DELETED, account().deleteAccount())
        val request = deletions.single()
        assertEquals("https://edge.example.com/delete-account", request.url.toString())
        assertEquals(HttpMethod.Post, request.method)
        assertEquals("Bearer token-1", request.headers["Authorization"])
        coVerifyOrder {
            push.forgetToken()
            storage.clearAll()
        }
        assertNothingLeft()
    }

    @Test
    fun `a failed deletion leaves everything alone`() = runBlocking {
        val item = repository.createItem("Filter", null, 90, "air")
        val cases = mapOf(
            HttpStatusCode.InternalServerError to DeleteAccountResult.SERVER_ERROR,
            HttpStatusCode.NotFound to DeleteAccountResult.SERVER_ERROR,
            null to DeleteAccountResult.NO_RESPONSE
        )
        for ((reply, expected) in cases) {
            deletionReplies += reply
            assertEquals(expected, account().deleteAccount())
        }
        assertEquals(DeleteAccountResult.NOT_CONFIGURED, account(baseUrl = "").deleteAccount())

        assertNotNull(repository.getItemById(item.id))
        assertTrue(auth.authState.value is AuthState.SignedIn)
        verify(exactly = 0) { storage.clearAll() }
        verify(exactly = 0) { revenueCat.onSignOut() }
    }

    @Test
    fun `an expired token is refreshed before giving up on deletion`() = runBlocking {
        deletionReplies += listOf(HttpStatusCode.Unauthorized, HttpStatusCode.OK)
        assertEquals(DeleteAccountResult.DELETED, account().deleteAccount())
        assertEquals("Bearer token-2", deletions.last().headers["Authorization"])
    }

    @Test
    fun `deletion with a dead session says so and keeps the data`() = runBlocking {
        val item = repository.createItem("Filter", null, 90, "air")
        auth.refreshResult = RefreshResult.EXPIRED
        deletionReplies += HttpStatusCode.Unauthorized
        assertEquals(DeleteAccountResult.UNAUTHORIZED, account().deleteAccount())
        assertNotNull(repository.getItemById(item.id))
    }

    @Test
    fun `leaving the screen mid-deletion doesn't leave the deleted account's data behind`() = runBlocking {
        repository.createItem("Filter", null, 90, "air")
        deletionReplies += HttpStatusCode.OK
        val reached = CompletableDeferred<Unit>()
        val resume = CompletableDeferred<Unit>()
        coEvery { push.forgetToken() } coAnswers {
            reached.complete(Unit)
            resume.await()
        }
        val screen = CoroutineScope(Dispatchers.Default)
        screen.async { account().deleteAccount() }
        reached.await()
        screen.cancel()
        resume.complete(Unit)
        withTimeout(5_000) { auth.authState.first { it == AuthState.SignedOut } }
        verify(timeout = 5_000) { analytics.identify(null) }
        assertNothingLeft()
    }
}
