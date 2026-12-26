package com.pearsonmedia.lastlogged.service

import io.ktor.client.HttpClient
import io.ktor.client.engine.HttpClientEngine
import io.ktor.client.plugins.HttpTimeout
import io.ktor.client.request.bearerAuth
import io.ktor.client.request.post
import io.ktor.http.HttpStatusCode
import java.io.IOException

enum class DeleteAccountResult { DELETED, NOT_CONFIGURED, UNAUTHORIZED, SERVER_ERROR, NO_RESPONSE }

/**
 * The edge service (`EDGE_FUNCTIONS_URL`), which is hosted separately from
 * Supabase.
 */
class EdgeFunctionsClient(baseUrl: String, engine: HttpClientEngine) {

    private val baseUrl = baseUrl.trim().trimEnd('/')

    private val http = HttpClient(engine) {
        install(HttpTimeout) { requestTimeoutMillis = TIMEOUT_MS }
    }

    val isConfigured: Boolean get() = baseUrl.isNotEmpty()

    /** Anything but a 200 means the account still exists. Calling it again is safe. */
    suspend fun deleteAccount(accessToken: String): DeleteAccountResult {
        if (!isConfigured) return DeleteAccountResult.NOT_CONFIGURED
        val status = try {
            http.post("$baseUrl/delete-account") { bearerAuth(accessToken) }.status
        } catch (e: IOException) {
            return DeleteAccountResult.NO_RESPONSE
        }
        return when (status) {
            HttpStatusCode.OK -> DeleteAccountResult.DELETED
            HttpStatusCode.Unauthorized -> DeleteAccountResult.UNAUTHORIZED
            else -> DeleteAccountResult.SERVER_ERROR
        }
    }

    private companion object {
        /** Deleting a long history touches a lot of rows. */
        const val TIMEOUT_MS = 60_000L
    }
}
