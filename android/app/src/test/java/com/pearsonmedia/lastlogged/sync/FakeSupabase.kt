package com.pearsonmedia.lastlogged.sync

import com.pearsonmedia.lastlogged.data.sync.SupabaseSyncRemote
import com.pearsonmedia.lastlogged.data.sync.SyncTables
import com.pearsonmedia.lastlogged.data.sync.parseInstant
import io.github.jan.supabase.SupabaseClient
import io.github.jan.supabase.createSupabaseClient
import io.github.jan.supabase.postgrest.Postgrest
import io.ktor.client.engine.mock.MockEngine
import io.ktor.client.engine.mock.MockRequestHandleScope
import io.ktor.client.engine.mock.respond
import io.ktor.client.engine.mock.toByteArray
import io.ktor.client.request.HttpRequestData
import io.ktor.client.request.HttpResponseData
import io.ktor.http.HttpMethod
import io.ktor.http.HttpStatusCode
import io.ktor.http.headersOf
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import java.time.Instant

/**
 * PostgREST in memory, behind the real supabase-kt client. It knows the columns
 * from the migrations and applies what the server does: row level security, not
 * null and foreign keys, last edit wins, a server clock, a derived
 * `last_completed_at`, filters, order and paging.
 */
class FakeSupabase {
    val tables = mapOf(
        SyncTables.CATEGORIES to linkedMapOf<String, JsonObject>(),
        SyncTables.TRACKERS to linkedMapOf(),
        SyncTables.LOGS to linkedMapOf()
    )
    private val columns = tables.keys.associateWith { MigrationColumns.of(it) }

    /** auth id to users.id */
    val profiles = mutableMapOf<String, String>()

    /** The session a request is made with. */
    var currentAuthId: String? = null

    var now: Instant = Instant.parse("2026-01-01T00:00:00.123456Z")
    val requests = mutableListOf<HttpRequestData>()

    /** Return a status to fail the request, or null to let it through. */
    var fault: (HttpRequestData) -> HttpStatusCode? = { null }

    /** Runs once a push has been applied but before the client hears about it. */
    var afterUpsert: suspend (table: String) -> Unit = {}

    fun rows(table: String): Collection<JsonObject> = tables.getValue(table).values
    fun upserts(table: String) = requests.filter { it.method == HttpMethod.Post && it.url.encodedPath.endsWith(table) }

    val client: SupabaseClient = createSupabaseClient("https://test.supabase.co", "anon") {
        httpEngine = MockEngine { handle(it) }
        accessToken = { "token" }
        install(Postgrest)
    }
    val remote = SupabaseSyncRemote(client)

    private suspend fun MockRequestHandleScope.handle(request: HttpRequestData): HttpResponseData {
        requests += request
        fault(request)?.let { return error(it, "XX000", "injected") }
        val table = request.url.encodedPath.substringAfterLast('/')
        if (table == "users") {
            val authId = request.url.parameters["auth_id"]!!.removePrefix("eq.")
            val id = profiles[authId].takeIf { authId == currentAuthId }
            return json(JsonArray(listOfNotNull(id?.let { buildJsonObject { put("id", JsonPrimitive(it)) } })))
        }
        return if (request.method == HttpMethod.Get) select(table, request) else upsert(table, request)
    }

    private fun MockRequestHandleScope.select(table: String, request: HttpRequestData): HttpResponseData {
        val params = request.url.parameters
        // Outside a group PostgREST takes quotes literally, so only this form works.
        check(params["updated_at"] == null)
        val since = params["and"]?.let(::sinceOf)
        val after = params["or"]?.let {
            val m = Regex("\\(updated_at\\.gt\\.\"?([^,\"]+)\"?,and\\(updated_at\\.eq\\.\"?([^,\"]+)\"?,id\\.gt\\.([^)]+)\\)\\)").matchEntire(it)
                ?: error("Unexpected filter $it")
            check(m.groupValues[1] == m.groupValues[2])
            parseInstant(m.groupValues[1]) to m.groupValues[3]
        }
        check(params.getAll("order") == listOf("updated_at.asc.nullslast,id.asc.nullslast") ||
            params["order"]!!.startsWith("updated_at.asc")) { "Unexpected order ${params["order"]}" }
        val order = compareBy<JsonObject>({ it.instant("updated_at") }, { it.text("id") })
        val page = rows(table)
            .filter { it.text("user_id") == profiles[currentAuthId] }
            .filter { since == null || it.instant("updated_at") >= since }
            .filter { row ->
                after == null || row.instant("updated_at") > after.first ||
                    (row.instant("updated_at") == after.first && row.text("id")!! > after.second)
            }
            .sortedWith(order)
            // PostgREST's own ceiling, whatever the client asks for.
            .take(minOf(params["limit"]?.toInt() ?: 1000, 1000))
        return json(JsonArray(page))
    }

    private suspend fun MockRequestHandleScope.upsert(table: String, request: HttpRequestData): HttpResponseData {
        val body = Json.parseToJsonElement(request.body.toByteArray().decodeToString()).jsonArray.map { it.jsonObject }
        val known = columns.getValue(table)
        check(request.url.parameters["on_conflict"] == "id")

        // One bad row fails the whole statement, as in Postgres.
        for (row in body) {
            (row.keys - known.keys).firstOrNull()?.let {
                return error(HttpStatusCode.BadRequest, "PGRST204", "no column $it")
            }
            if (row.text("user_id") != profiles[currentAuthId]) return error(HttpStatusCode.Forbidden, "42501", "rls")
            known.values.firstOrNull { it.notNull && (row[it.name] ?: if (it.hasDefault) JsonPrimitive(0) else JsonNull) is JsonNull }
                ?.let { return error(HttpStatusCode.BadRequest, "23502", "null ${it.name}") }
            if (row.text("name")?.isBlank() == true) return error(HttpStatusCode.BadRequest, "23514", "blank name")
            val parentOk = when (table) {
                SyncTables.TRACKERS -> row.text("category_id") in tables.getValue(SyncTables.CATEGORIES)
                SyncTables.LOGS -> row.text("tracker_item_id") in tables.getValue(SyncTables.TRACKERS)
                else -> true
            }
            if (!parentOk) return error(HttpStatusCode.Conflict, "23503", "fk")
        }
        body.forEach { store(table, it) }
        afterUpsert(table)
        return respond("", HttpStatusCode.Created)
    }

    private fun store(table: String, row: JsonObject) {
        now = now.plusNanos(1_000)
        val id = row.text("id")!!
        val old = tables.getValue(table)[id]
        if (old != null && row.instant("client_updated_at") < old.instant("client_updated_at")) return
        val stored = (old.orEmpty() + row).toMutableMap()
        stored["updated_at"] = JsonPrimitive(pgTime(now))
        for (key in listOf("client_updated_at", "created_at", "completed_at", "last_completed_at", "deleted_at")) {
            row.text(key)?.let { stored[key] = JsonPrimitive(pgTime(parseInstant(it))) }
        }
        tables.getValue(table)[id] = JsonObject(stored)
        if (table == SyncTables.LOGS) derive(row.text("tracker_item_id")!!)
    }

    private fun derive(trackerId: String) {
        val items = tables.getValue(SyncTables.TRACKERS)
        val latest = rows(SyncTables.LOGS)
            .filter { it.text("tracker_item_id") == trackerId && it.text("deleted_at") == null }
            .maxOfOrNull { it.instant("completed_at") }
        now = now.plusNanos(1_000)
        items[trackerId] = JsonObject(
            items.getValue(trackerId) + mapOf(
                "last_completed_at" to (latest?.let { JsonPrimitive(pgTime(it)) } ?: JsonNull),
                "updated_at" to JsonPrimitive(pgTime(now))
            )
        )
    }

    fun sinceOf(filter: String): Instant =
        parseInstant(Regex("\\(updated_at\\.gte\\.\"([^\"]+)\"\\)").matchEntire(filter)!!.groupValues[1])

    /** Writes a row the way another client would, then lets the server stamp it. */
    fun seed(table: String, vararg values: Pair<String, Any?>) = store(
        table,
        JsonObject(
            values.associate { (k, v) ->
                k to when (v) {
                    null -> JsonNull
                    is Number -> JsonPrimitive(v)
                    is Boolean -> JsonPrimitive(v)
                    else -> JsonPrimitive(v.toString())
                }
            }
        )
    )

    private fun MockRequestHandleScope.json(body: JsonElement) =
        respond(body.toString(), HttpStatusCode.OK, headersOf("Content-Type", "application/json"))

    private fun MockRequestHandleScope.error(status: HttpStatusCode, code: String, message: String) = respond(
        buildJsonObject {
            put("code", JsonPrimitive(code))
            put("message", JsonPrimitive(message))
            put("details", JsonNull)
            put("hint", JsonNull)
        }.toString(),
        status,
        headersOf("Content-Type", "application/json")
    )

    private fun pgTime(instant: Instant) = instant.toString().removeSuffix("Z") + "+00:00"
}

fun JsonObject.text(key: String): String? = this[key]?.jsonPrimitive?.contentOrNull
fun JsonObject.instant(key: String): Instant = parseInstant(text(key)!!)
