package com.pearsonmedia.lastlogged.service

import androidx.test.ext.junit.runners.AndroidJUnit4
import com.pearsonmedia.lastlogged.sync.MigrationColumns
import com.pearsonmedia.lastlogged.sync.text
import io.github.jan.supabase.auth.Auth
import io.github.jan.supabase.auth.MemoryCodeVerifierCache
import io.github.jan.supabase.auth.MemorySessionManager
import io.github.jan.supabase.auth.auth
import io.github.jan.supabase.auth.user.UserInfo
import io.github.jan.supabase.auth.user.UserSession
import io.github.jan.supabase.createSupabaseClient
import io.github.jan.supabase.postgrest.Postgrest
import io.ktor.client.engine.mock.MockEngine
import io.ktor.client.engine.mock.respond
import io.ktor.client.engine.mock.toByteArray
import io.ktor.client.request.HttpRequestData
import io.ktor.http.HttpMethod
import io.ktor.http.HttpStatusCode
import io.ktor.http.headersOf
import io.mockk.every
import io.mockk.mockk
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.io.IOException
import java.time.Instant

@RunWith(AndroidJUnit4::class)
class SupabaseServiceTest {

    private val requests = mutableListOf<HttpRequestData>()
    private var status: HttpStatusCode? = HttpStatusCode.OK
    private var body = "{}"
    private val prefs = mutableMapOf<String, String>()
    private val storage = mockk<SecureStorageService> {
        every { getString(any(), any()) } answers { prefs[firstArg()] }
        every { setString(any(), any()) } answers { prefs[firstArg()] = secondArg() }
        every { remove(any()) } answers { prefs.remove(firstArg<String>()) }
    }
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)

    private val client = createSupabaseClient("https://test.supabase.co", "anon") {
        httpEngine = MockEngine { request ->
            requests += request
            respond(
                body,
                status ?: throw IOException("no route"),
                headersOf("Content-Type", "application/json")
            )
        }
        install(Auth) {
            sessionManager = MemorySessionManager()
            codeVerifierCache = MemoryCodeVerifierCache()
            enableLifecycleCallbacks = false
            alwaysAutoRefresh = false
            autoLoadFromStorage = false
        }
        install(Postgrest)
    }
    private val service = SupabaseService(client, storage, scope)

    @After
    fun close() = scope.cancel()

    @OptIn(kotlin.time.ExperimentalTime::class)
    private suspend fun signIn() {
        client.auth.importSession(
            UserSession(
                accessToken = "access", refreshToken = "refresh", expiresIn = 3600, tokenType = "bearer",
                user = UserInfo(id = "AAAA-1", aud = "authenticated", email = "a@example.com")
            ),
            autoRefresh = false
        )
        service.authState.first { it is AuthState.SignedIn }
    }

    private suspend fun HttpRequestData.json(): JsonObject =
        Json.parseToJsonElement(body.toByteArray().decodeToString()).jsonObject

    @Test
    fun `sign-up records the agreement and sends the reader to the confirmation page`() = runBlocking {
        body = """{"id":"x","aud":"authenticated"}"""
        val agreedAt = Instant.parse("2026-02-03T04:05:06Z")
        service.signUpEmail("a@example.com", "Password1", agreedAt, fullName = "Alice")
        val request = requests.single()
        assertTrue(request.url.encodedPath.endsWith("/signup"))
        assertEquals(SupabaseService.EMAIL_CONFIRMED_URL, request.url.parameters["redirect_to"])
        val metadata = request.json().getValue("data").jsonObject
        assertEquals("2026-02-03T04:05:06Z", metadata.text("agreed_to_terms_at"))
        assertEquals("Alice", metadata.text("full_name"))
        assertFalse("clients never create profiles", requests.any { "/rest/" in it.url.encodedPath })
    }

    @Test
    fun `password reset lands on the website`() = runBlocking {
        service.resetPassword("a@example.com")
        assertEquals(SupabaseService.RESET_PASSWORD_URL, requests.single().url.parameters["redirect_to"])
    }

    @Test
    fun `the auth id is lower case`() = runBlocking {
        signIn()
        assertEquals(AuthState.SignedIn("aaaa-1", "a@example.com"), service.authState.value)
    }

    @Test
    fun `device registration goes through the RPCs`() = runBlocking {
        assertFalse("needs a session", service.registerDeviceToken("fcm", "Pixel"))
        assertTrue(requests.isEmpty())
        signIn()
        body = "null"
        assertTrue(service.registerDeviceToken("fcm", null))
        assertTrue(service.unregisterDeviceToken("fcm"))
        val (register, unregister) = requests
        assertTrue(register.url.encodedPath.endsWith("/rpc/register_device"))
        assertEquals(setOf("p_token", "p_platform", "p_device_name"), register.json().keys)
        assertEquals("android", register.json().text("p_platform"))
        assertEquals(JsonNull, register.json()["p_device_name"])
        assertTrue(unregister.url.encodedPath.endsWith("/rpc/unregister_device"))
        assertEquals(setOf("p_token"), unregister.json().keys)
        status = HttpStatusCode.InternalServerError
        assertFalse(service.registerDeviceToken("fcm", null))
    }

    @Test
    fun `a Google sign-in's agreement is sent once the profile can be updated`() = runBlocking {
        status = HttpStatusCode.BadRequest
        body = """{"error_code":"bad_jwt","msg":"x"}"""
        assertTrue(runCatching { service.signInWithGoogle("id-token") }.isFailure)
        assertTrue("nothing kept after a failed sign-in", prefs.isEmpty())

        signIn()
        requests.clear()
        prefs["pending_terms_agreed_at"] = "2026-02-03T04:05:06Z"
        status = null
        service.submitPendingTermsAgreement("aaaa-1")
        assertEquals("kept for the next try", 1, prefs.size)

        status = HttpStatusCode.NoContent
        body = ""
        service.submitPendingTermsAgreement("aaaa-1")
        assertTrue(prefs.isEmpty())
        val request = requests.last()
        assertEquals(HttpMethod.Patch, request.method)
        assertEquals("eq.aaaa-1", request.url.parameters["auth_id"])
        assertEquals("is.null", request.url.parameters["agreed_to_terms_at"])
        assertEquals("2026-02-03T04:05:06Z", request.json().text("agreed_to_terms_at"))
    }

    @Test
    fun `reminder settings are written to the account's own profile`() = runBlocking {
        signIn()
        requests.clear()
        status = HttpStatusCode.NoContent
        body = ""
        service.updateReminderProfile("aaaa-1", ReminderProfile("America/Chicago", 18, true))
        service.updateReminderProfile("aaaa-1", ReminderProfile(null, 9, false))
        val (full, withoutZone) = requests
        assertEquals(HttpMethod.Patch, full.method)
        assertTrue(full.url.encodedPath.endsWith("/users"))
        assertEquals("eq.aaaa-1", full.url.parameters["auth_id"])
        assertEquals(
            Json.parseToJsonElement("""{"timezone":"America/Chicago","reminder_hour":18,"reminders_enabled":true}"""),
            full.json()
        )
        assertEquals(setOf("reminder_hour", "reminders_enabled"), withoutZone.json().keys)
        assertTrue(MigrationColumns.of("users").keys.containsAll(full.json().keys))

        // The server doesn't know the zone: the other settings still get there.
        requests.clear()
        status = HttpStatusCode.BadRequest
        body = """{"code":"22023","message":"time zone not recognized","details":null,"hint":null}"""
        assertTrue(runCatching { service.updateReminderProfile("aaaa-1", ReminderProfile("New/Zone", 18, true)) }.isFailure)
        assertEquals(2, requests.size)
        assertEquals(setOf("reminder_hour", "reminders_enabled"), requests.last().json().keys)
        requests.clear()
        body = """{"code":"42501","message":"x","details":null,"hint":null}"""
        assertTrue(runCatching { service.updateReminderProfile("aaaa-1", ReminderProfile("UTC", 18, true)) }.isFailure)
        assertEquals("other refusals aren't about the zone", 1, requests.size)
    }

    @Test
    fun `a refused refresh ends the session, a lost connection doesn't`() = runBlocking {
        signIn()
        status = null
        assertEquals(RefreshResult.UNREACHABLE, service.refreshSession())
        assertTrue(service.authState.value is AuthState.SignedIn)

        status = HttpStatusCode.BadRequest
        body = """{"code":400,"error_code":"refresh_token_not_found","msg":"x"}"""
        assertEquals(RefreshResult.EXPIRED, service.refreshSession())
        assertEquals(AuthState.SignedOut, service.authState.value)
        assertNull(service.accessToken())
    }

    @Test
    fun `sign-out ends this device's session only, and works offline`() = runBlocking {
        signIn()
        status = HttpStatusCode.NoContent
        body = ""
        service.endSession()
        assertEquals("local", requests.last().url.parameters["scope"])
        assertNull(service.accessToken())

        signIn()
        status = null
        service.endSession()
        assertNull(service.accessToken())
        assertEquals(AuthState.SignedOut, service.authState.value)
    }
}
