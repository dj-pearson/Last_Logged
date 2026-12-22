package com.pearsonmedia.lastlogged.sync

import android.content.Context
import androidx.room.Room
import androidx.test.core.app.ApplicationProvider
import com.pearsonmedia.lastlogged.data.local.AppDatabase
import com.pearsonmedia.lastlogged.data.repository.TrackerRepository
import com.pearsonmedia.lastlogged.data.sync.RetryPolicy
import com.pearsonmedia.lastlogged.data.sync.SyncEngine
import com.pearsonmedia.lastlogged.data.sync.SyncReport
import io.mockk.mockk

fun inMemoryDatabase(): AppDatabase = Room
    .inMemoryDatabaseBuilder(ApplicationProvider.getApplicationContext<Context>(), AppDatabase::class.java)
    .allowMainThreadQueries()
    .build()

/** One installation: real Room, real repository and real engine, sharing a server. */
class TestPhone(private val server: FakeSupabase, var clock: Long = 1_767_000_000_000) {
    val db = inMemoryDatabase()
    var changes = 0
    val conflicts = mutableListOf<String>()
    val repository = TrackerRepository(db, mockk(relaxed = true), { true }) { changes++ }.also { it.clock = { clock } }
    val engine = SyncEngine(
        db = db,
        remote = server.remote,
        retry = RetryPolicy { },
        onConflict = { conflicts += it },
        clock = { clock }
    )
    val dao get() = db.syncDao()

    suspend fun syncAs(authId: String): SyncReport {
        server.currentAuthId = authId
        return engine.sync(authId)
    }
}
