package com.pearsonmedia.lastlogged.data.sync

import kotlinx.coroutines.delay

/**
 * Four attempts, waiting 2, 4 and 8 seconds. Only failures that a retry can fix
 * are retried: no response, 408, 429 and 5xx. Every other 4xx would fail the same
 * way again.
 */
class RetryPolicy(private val wait: suspend (Long) -> Unit = { delay(it) }) {

    suspend fun <T> run(block: suspend () -> T): T {
        for (delayMs in DELAYS_MS) {
            try {
                return block()
            } catch (e: SyncException) {
                if (!e.isTransient) throw e
                wait(delayMs)
            }
        }
        return block()
    }

    companion object {
        val DELAYS_MS = listOf(2_000L, 4_000L, 8_000L)

        fun isTransient(status: Int?): Boolean =
            status == null || status == 408 || status == 429 || status >= 500
    }
}
