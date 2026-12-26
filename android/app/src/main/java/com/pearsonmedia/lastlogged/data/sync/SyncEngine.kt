package com.pearsonmedia.lastlogged.data.sync

import androidx.room.withTransaction
import com.pearsonmedia.lastlogged.data.local.AppDatabase
import com.pearsonmedia.lastlogged.data.local.entity.SyncState
import com.pearsonmedia.lastlogged.data.local.entity.SyncStatus
import com.pearsonmedia.lastlogged.data.local.entity.TrackerItem
import com.pearsonmedia.lastlogged.data.repository.DefaultCategories
import com.pearsonmedia.lastlogged.util.AppLog
import com.pearsonmedia.lastlogged.util.CategoryTemplates
import kotlinx.serialization.KSerializer
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.JsonArray
import java.time.Duration
import java.time.format.DateTimeParseException

/** What one pass did. [rejected] rows were refused by the server for good. */
data class SyncReport(val pulled: Int, val pushed: Int, val rejected: Int)

/**
 * One sync pass, following the rules in docs/platform-contract.md:
 *
 * - pull categories, trackers and logs, then push them in the same order, then
 *   move the cursor;
 * - the later `client_updated_at` wins. An unsynced local row survives a pull only
 *   if it's newer than the pulled one;
 * - a pushed row is marked synced only if it wasn't edited while the push ran.
 *
 * Not re-entrant: `SyncService` runs passes one at a time.
 */
class SyncEngine(
    private val db: AppDatabase,
    private val remote: SyncRemote,
    private val retry: RetryPolicy = RetryPolicy(),
    private val onConflict: (rowId: String) -> Unit = {},
    private val clock: () -> Long = System::currentTimeMillis
) {
    private val dao = db.syncDao()

    suspend fun sync(authId: String): SyncReport {
        val state = claim(authId)
        val userId = state.remoteUserId ?: resolveUserId(authId)

        // The server purges tombstones after 90 days. A phone that was away for long
        // may have missed some, so it reads everything and drops what's gone.
        val isStale = state.lastSyncedAt != null && clock() - state.lastSyncedAt >= MAX_CURSOR_AGE_MS
        val pull = Pull(since = state.cursor?.takeUnless { isStale }?.let(::overlapStart))
        pull.run()
        if (isStale && pull.orphans == 0) pull.dropRowsMissingOnServer()

        if (state.cursor == null) mergeFirstSync()
        DefaultCategories.fileUncategorized(db, clock())

        val push = Push(userId)
        push.run()

        db.withTransaction {
            val current = dao.getState() ?: return@withTransaction
            dao.saveState(
                current.copy(
                    // An orphaned log means its tracker is still on the way, so the
                    // same range has to be read again.
                    cursor = if (pull.orphans == 0) laterOf(current.cursor, pull.cursor) else current.cursor,
                    lastSyncedAt = clock()
                )
            )
        }
        return SyncReport(pull.applied, push.pushed, push.rejected)
    }

    // --- Ownership ---

    /**
     * Ties the database to [authId]. Anonymous data is adopted. Data that belongs
     * to a different account is removed, so it can't be uploaded to this one.
     */
    private suspend fun claim(authId: String): SyncState = db.withTransaction {
        val existing = dao.getState()
        if (existing?.ownerAuthId == authId) return@withTransaction existing

        if (existing?.ownerAuthId != null) {
            wipe()
        } else {
            dao.requeueCategories(all = true)
            dao.requeueItems(all = true)
            dao.requeueLogs(all = true)
        }
        SyncState(ownerAuthId = authId).also { dao.saveState(it) }
    }

    private suspend fun resolveUserId(authId: String): String {
        val userId = retry.run { remote.findUserId(authId) }
            ?: throw SyncException(404, null, "The account has no profile row yet")
        db.withTransaction {
            dao.getState()?.let { dao.saveState(it.copy(remoteUserId = userId)) }
        }
        return userId
    }

    /** Removes every row, the owner and the cursor. */
    suspend fun wipe() = db.withTransaction {
        dao.deleteAllLogs()
        dao.deleteAllItems()
        dao.deleteAllCategories()
        dao.deleteState()
    }

    // --- Pull ---

    private inner class Pull(private val since: String?) {
        var applied = 0
        var orphans = 0
        var cursor: String? = null
        private val touchedItems = mutableSetOf<String>()
        private val seen = mutableSetOf<String>()

        suspend fun run() {
            pages(SyncTables.CATEGORIES, TrackerCategoryRow.serializer()) { rows ->
                dao.upsertCategories(
                    rows.filter { row ->
                        val local = dao.getCategory(row.id)
                        accepts(row, local?.syncStatus, local?.updatedAt)
                    }.map { it.toEntity() }
                )
            }
            pages(SyncTables.TRACKERS, TrackerItemRow.serializer()) { rows ->
                dao.upsertItems(
                    rows.filter { row ->
                        val local = dao.getItem(row.id)
                        accepts(row, local?.syncStatus, local?.updatedAt)
                    }.map { it.toEntity() }
                )
                touchedItems += rows.map { it.id }
            }
            pages(SyncTables.LOGS, CompletionLogRow.serializer()) { rows ->
                dao.upsertLogs(
                    rows.filter { row ->
                        if (dao.getItem(row.trackerItemId) == null) {
                            orphans++
                            return@filter false
                        }
                        touchedItems += row.trackerItemId
                        val local = dao.getLog(row.id)
                        accepts(row, local?.syncStatus, local?.updatedAt)
                    }.map { it.toEntity() }
                )
            }
            db.withTransaction { touchedItems.forEach { dao.recomputeLastCompleted(it) } }
        }

        /**
         * Only after a full read. A row the server doesn't send was deleted so long ago that it
         * has forgotten it. Unsynced rows stay, moved off a category that is gone. Entries go
         * with their tracker: the server would refuse them.
         */
        suspend fun dropRowsMissingOnServer() = db.withTransaction {
            // An unsent deletion of something the server doesn't have is already done.
            fun isForgotten(id: String, status: SyncStatus, deletedAt: Long?) =
                id !in seen && (status == SyncStatus.SYNCED || deletedAt != null)
            dao.getAllLogs().filter { isForgotten(it.id, it.syncStatus, it.deletedAt) }
                .forEach { dao.hardDeleteLog(it.id) }
            dao.getAllItems().filter { isForgotten(it.id, it.syncStatus, it.deletedAt) }
                .forEach { dao.hardDeleteItem(it.id) }
            dao.getAllCategories().filter { isForgotten(it.id, it.syncStatus, it.deletedAt) }
                .forEach { dao.hardDeleteCategory(it.id) }

            val categories = dao.getAllCategories()
            val known = categories.map { it.id }.toSet()
            val homeless = dao.getAllItems().filter { it.categoryId != null && it.categoryId !in known }
            if (homeless.isEmpty()) return@withTransaction
            if (categories.none { it.deletedAt == null }) DefaultCategories.seed(db, clock())
            val first = dao.getAllCategories().filter { it.deletedAt == null }.minBy { it.sortOrder }.id
            dao.upsertItems(
                homeless.map {
                    it.copy(
                        categoryId = first, syncStatus = SyncStatus.PENDING, updatedAt = maxOf(clock(), it.updatedAt + 1)
                    )
                }
            )
        }

        private fun accepts(row: RemoteRow, localStatus: SyncStatus?, localEditedAt: Long?): Boolean {
            if (localStatus == null || localEditedAt == null || localStatus == SyncStatus.SYNCED) {
                applied++
                return true
            }
            if (localEditedAt > row.editedAt) return false
            // Equal times are this device's own push coming back.
            if (localEditedAt < row.editedAt) onConflict(row.id)
            applied++
            return true
        }

        private suspend fun <T : RemoteRow> pages(
            table: String,
            serializer: KSerializer<T>,
            apply: suspend (List<T>) -> Unit
        ) {
            var after: PageKey? = null
            while (true) {
                val page = retry.run { remote.fetchPage(table, since, after, PAGE_SIZE) }
                page.forEach { seen += SyncJson.decodeFromJsonElement(PageKeyRow.serializer(), it).id }
                val rows = page.mapNotNull { json ->
                    try {
                        SyncJson.decodeFromJsonElement(serializer, json)
                            .also { it.toEntityOrThrow() }
                    } catch (e: SerializationException) {
                        // One unreadable row must not hide all the others.
                        AppLog.w(TAG, "Skipped an unreadable row in $table")
                        null
                    } catch (e: DateTimeParseException) {
                        AppLog.w(TAG, "Skipped a row with a bad date in $table")
                        null
                    }
                }
                db.withTransaction { apply(rows) }

                val last = page.lastOrNull() ?: return
                val key = SyncJson.decodeFromJsonElement(PageKeyRow.serializer(), last)
                cursor = laterOf(cursor, key.updatedAt)
                if (page.size < PAGE_SIZE) return
                after = PageKey(key.updatedAt, key.id)
            }
        }
    }

    private fun RemoteRow.toEntityOrThrow() {
        when (this) {
            is TrackerCategoryRow -> toEntity()
            is TrackerItemRow -> toEntity()
            is CompletionLogRow -> toEntity()
        }
    }

    // --- First sign-in ---

    /**
     * Folds what the app created on its own into what the account already has: a
     * starter category is replaced by the account's category of the same name, and
     * an unused starter tracker by the account's copy. Everything else stays and
     * gets pushed.
     */
    private suspend fun mergeFirstSync() = db.withTransaction {
        val categories = dao.getAllCategories().filter { it.deletedAt == null }
        val remoteCategories = categories.filter { it.syncStatus == SyncStatus.SYNCED }
        categories
            .filter { it.syncStatus != SyncStatus.SYNCED && it.isDefault }
            .forEach { local ->
                val match = remoteCategories.firstOrNull { it.name.sameNameAs(local.name) } ?: return@forEach
                dao.repointItems(from = local.id, to = match.id)
                dao.hardDeleteCategory(local.id)
            }

        val items = dao.getAllItems().filter { it.deletedAt == null }
        val remoteItems = items.filter { it.syncStatus == SyncStatus.SYNCED }
        items
            .filter { it.syncStatus != SyncStatus.SYNCED && it.isStarter() }
            .forEach { local ->
                val duplicate = remoteItems.any {
                    it.categoryId == local.categoryId && it.name.sameNameAs(local.name)
                }
                if (duplicate && dao.countLiveLogs(local.id) == 0) dao.hardDeleteItem(local.id)
            }

        // A brand new account reached from a wiped phone would have nowhere to
        // file a tracker.
        if (dao.getAllCategories().none { it.deletedAt == null }) {
            DefaultCategories.seed(db, clock())
        }
    }

    private fun String.sameNameAs(other: String) = trim().equals(other.trim(), ignoreCase = true)

    private fun TrackerItem.isStarter() = STARTER_NAMES.any { it.sameNameAs(name) }

    // --- Push ---

    private inner class Push(private val userId: String) {
        var pushed = 0
        var rejected = 0

        suspend fun run() {
            push(SyncTables.CATEGORIES, dao.getPendingCategories(), TrackerCategoryRow.serializer(), { it.toRow(userId) }) { row, status ->
                dao.setCategoryStatus(row.id, row.updatedAt, status)
            }
            push(SyncTables.TRACKERS, dao.getPendingItems(), TrackerItemRow.serializer(), { it.toRow(userId) }) { row, status ->
                dao.setItemStatus(row.id, row.updatedAt, status)
            }
            push(SyncTables.LOGS, dao.getPendingLogs(), CompletionLogRow.serializer(), { it.toRow(userId) }) { row, status ->
                dao.setLogStatus(row.id, row.updatedAt, status)
            }
        }

        private suspend fun <E, R> push(
            table: String,
            pending: List<E>,
            serializer: KSerializer<R>,
            toRow: (E) -> R,
            setStatus: suspend (E, SyncStatus) -> Unit
        ) {
            for (batch in pending.chunked(PUSH_BATCH)) {
                try {
                    send(table, batch, serializer, toRow, setStatus)
                } catch (e: SyncException) {
                    if (!e.isRowError) throw e
                    // PostgREST refuses the whole batch for one bad row, so send
                    // them one by one to find it and let the rest through.
                    for (row in batch) {
                        try {
                            send(table, listOf(row), serializer, toRow, setStatus)
                        } catch (rowError: SyncException) {
                            if (!rowError.isRowError) throw rowError
                            AppLog.w(TAG, "The server refused a row in $table", rowError)
                            setStatus(row, SyncStatus.REJECTED)
                            rejected++
                        }
                    }
                }
            }
        }

        private suspend fun <E, R> send(
            table: String,
            batch: List<E>,
            serializer: KSerializer<R>,
            toRow: (E) -> R,
            setStatus: suspend (E, SyncStatus) -> Unit
        ) {
            val json = JsonArray(batch.map { SyncJson.encodeToJsonElement(serializer, toRow(it)) })
            retry.run { remote.upsert(table, json) }
            db.withTransaction { batch.forEach { setStatus(it, SyncStatus.SYNCED) } }
            pushed += batch.size
        }
    }

    companion object {
        private const val TAG = "SyncEngine"
        const val PAGE_SIZE = 500
        const val PUSH_BATCH = 200
        internal val MAX_CURSOR_AGE_MS = Duration.ofDays(90).toMillis()

        /** Covers rows whose transaction committed after a later one was read. */
        private val CURSOR_OVERLAP = Duration.ofMinutes(5)

        private val STARTER_NAMES = CategoryTemplates.defaultCategories
            .flatMap { CategoryTemplates.templatesFor(it.name) }
            .map { it.name }

        internal fun overlapStart(cursor: String): String =
            parseInstant(cursor).minus(CURSOR_OVERLAP).toString()

        internal fun laterOf(a: String?, b: String?): String? = when {
            a == null -> b
            b == null -> a
            parseInstant(b).isAfter(parseInstant(a)) -> b
            else -> a
        }
    }
}
