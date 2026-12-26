package com.pearsonmedia.lastlogged

import com.pearsonmedia.lastlogged.data.sync.RetryPolicy
import com.pearsonmedia.lastlogged.data.sync.SyncException
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class SyncRetryTest {

    private val waits = mutableListOf<Long>()
    private val policy = RetryPolicy { waits += it }
    private var attempts = 0

    private fun failing(status: Int?, times: Int = Int.MAX_VALUE): String = runBlocking {
        policy.run {
            attempts++
            if (attempts <= times) throw SyncException(status, null, "status $status")
            "ok"
        }
    }

    @Test
    fun `success needs one attempt`() {
        assertEquals("ok", failing(503, times = 0))
        assertEquals(1, attempts)
        assertTrue(waits.isEmpty())
    }

    @Test
    fun `recovers when a later attempt works`() {
        assertEquals("ok", failing(503, times = 2))
        assertEquals(3, attempts)
        assertEquals(listOf(2_000L, 4_000L), waits)
    }

    @Test
    fun `gives up after four attempts with doubling waits`() {
        assertThrows(SyncException::class.java) { failing(500) }
        assertEquals(4, attempts)
        assertEquals(listOf(2_000L, 4_000L, 8_000L), waits)
    }

    @Test
    fun `client errors are not retried`() {
        for (status in listOf(400, 401, 403, 404, 409, 422)) {
            attempts = 0
            assertThrows(SyncException::class.java) { failing(status) }
            assertEquals("HTTP $status", 1, attempts)
        }
    }

    @Test
    fun `timeouts, throttling, server errors and lost connections are transient`() {
        for (status in listOf(null, 408, 429, 500, 502, 503)) {
            assertTrue("$status", RetryPolicy.isTransient(status))
        }
        assertFalse(RetryPolicy.isTransient(403))
    }

    @Test
    fun `only the server refusing a row counts as a row error`() {
        assertTrue(SyncException(403, "42501", "").isRowError)
        assertTrue(SyncException(409, "23503", "").isRowError)
        assertTrue(SyncException(400, "23514", "").isRowError)
        // An unknown column is a broken build, not a bad row.
        assertFalse(SyncException(400, "PGRST204", "").isRowError)
        assertFalse(SyncException(401, "PGRST301", "").isRowError)
        assertFalse(SyncException(500, null, "").isRowError)
    }
}
