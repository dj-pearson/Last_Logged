package com.pearsonmedia.lastlogged.data.sync

import io.github.jan.supabase.SupabaseClient
import io.github.jan.supabase.exceptions.RestException
import io.github.jan.supabase.postgrest.exception.PostgrestRestException
import io.github.jan.supabase.postgrest.postgrest
import io.github.jan.supabase.postgrest.query.Columns
import io.github.jan.supabase.postgrest.query.Order
import kotlinx.coroutines.CancellationException
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonPrimitive
import java.io.IOException
import javax.inject.Inject
import javax.inject.Singleton

/** Position after the last row of a page, in `updated_at, id` order. */
data class PageKey(val updatedAt: String, val id: String)

/** The server side of sync. Every failure is thrown as a [SyncException]. */
interface SyncRemote {
    /** `public.users.id` for the signed-in account, or null if the profile doesn't exist yet. */
    suspend fun findUserId(authId: String): String?

    suspend fun fetchPage(table: String, since: String?, after: PageKey?, limit: Int): List<JsonObject>

    suspend fun upsert(table: String, rows: JsonArray)
}

/**
 * [status] is the HTTP status, or null when no response arrived. [code] is the
 * SQLSTATE or PGRST code from PostgREST.
 */
class SyncException(
    val status: Int?,
    val code: String? = null,
    message: String,
    cause: Throwable? = null
) : Exception(message, cause) {

    val isTransient: Boolean get() = RetryPolicy.isTransient(status)

    val isUnauthorized: Boolean get() = status == 401

    /**
     * The server looked at the row and said no: a constraint, a bad value, or row
     * level security. PGRST codes mean the request itself didn't fit the schema,
     * which is no single row's fault.
     */
    val isRowError: Boolean
        get() = status in ROW_ERROR_STATUSES && code?.startsWith("PGRST") != true

    private companion object {
        val ROW_ERROR_STATUSES = setOf(400, 403, 409, 422)
    }
}

@Singleton
class SupabaseSyncRemote @Inject constructor(
    private val client: SupabaseClient
) : SyncRemote {

    override suspend fun findUserId(authId: String): String? = translate {
        client.postgrest.from("users")
            .select(Columns.list("id")) { filter { eq("auth_id", authId) } }
            .decodeList<JsonObject>()
            .firstOrNull()
            ?.getValue("id")?.jsonPrimitive?.content
    }

    /**
     * Keyset paging. An offset would skip rows whenever one ahead of it is edited
     * mid-pull, because the edit moves that row to the end of the order.
     */
    override suspend fun fetchPage(
        table: String,
        since: String?,
        after: PageKey?,
        limit: Int
    ): List<JsonObject> = translate {
        client.postgrest.from(table).select {
            filter {
                if (after != null) {
                    or {
                        gt("updated_at", after.updatedAt)
                        and {
                            eq("updated_at", after.updatedAt)
                            gt("id", after.id)
                        }
                    }
                } else if (since != null) {
                    // supabase-kt quotes any value holding a ':' or '.'. PostgREST only
                    // unquotes inside a group; elsewhere the quotes reach Postgres.
                    and { gte("updated_at", since) }
                }
            }
            order("updated_at", Order.ASCENDING)
            order("id", Order.ASCENDING)
            limit(limit.toLong())
        }.decodeList<JsonObject>()
    }

    override suspend fun upsert(table: String, rows: JsonArray) {
        translate {
            client.postgrest.from(table).upsert(rows) { onConflict = "id" }
        }
    }

    private suspend fun <T> translate(block: suspend () -> T): T = try {
        block()
    } catch (e: CancellationException) {
        throw e
    } catch (e: RestException) {
        val code = (e as? PostgrestRestException)?.code
        throw SyncException(e.statusCode, code, "HTTP ${e.statusCode} ${code.orEmpty()}".trim(), e)
    } catch (e: IOException) {
        throw SyncException(null, null, "No response from the server", e)
    }
}
