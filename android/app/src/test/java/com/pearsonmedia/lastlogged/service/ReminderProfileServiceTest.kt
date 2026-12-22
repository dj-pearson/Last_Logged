package com.pearsonmedia.lastlogged.service

import io.mockk.every
import io.mockk.mockk
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.IOException

class ReminderProfileServiceTest {

    private val auth = FakeAuth()
    private val prefs = mutableMapOf<String, String>()
    private var hour = 9
    private var enabled = true
    private var zone = "America/Chicago"
    private val storage = mockk<SecureStorageService> {
        every { getString(any()) } answers { prefs[firstArg()] }
        every { getString(any(), any()) } answers { prefs[firstArg()] }
        every { setString(any(), any()) } answers { prefs[firstArg()] = secondArg() }
        every { getDefaultReminderHour() } answers { hour }
        every { getRemindersEnabled() } answers { enabled }
    }
    private val service = ReminderProfileService(auth, storage).also { it.zoneName = { zone } }

    private fun send(authId: String = "alice") = runBlocking { service.send(authId) }

    @Test
    fun `settings are sent once, and again when one changes`() {
        repeat(3) { send() }
        assertEquals(listOf(ReminderProfile("America/Chicago", 9, true)), auth.profiles)
        hour = 18
        send()
        enabled = false
        send()
        zone = "Europe/Berlin"
        send()
        send()
        assertEquals(4, auth.profiles.size)
        assertEquals(ReminderProfile("Europe/Berlin", 18, false), auth.profiles.last())
        send("bob")
        assertEquals("another account hasn't been told", 5, auth.profiles.size)
    }

    @Test
    fun `a change made offline is sent when the network is back`() {
        auth.profileFailure = IOException("no route")
        send()
        assertTrue("nothing marked as sent", prefs.isEmpty())
        auth.profileFailure = null
        send()
        assertEquals(1, auth.profiles.size)
    }

    @Test
    fun `only IANA names are sent`() {
        for (name in listOf("GMT-06:00", "UTC+2", "SystemV/CST6", "Moon/Base", "")) {
            assertFalse(name, ReminderProfileService.isIanaName(name))
        }
        for (name in listOf("America/Argentina/Buenos_Aires", "UTC", "Asia/Kolkata")) {
            assertTrue(name, ReminderProfileService.isIanaName(name))
        }
        zone = "GMT-06:00"
        send()
        assertEquals(ReminderProfile(null, 9, true), auth.profiles.single())
    }
}
