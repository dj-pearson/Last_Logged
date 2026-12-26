package com.pearsonmedia.lastlogged.service

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.work.Configuration
import androidx.work.ListenableWorker.Result
import androidx.work.NetworkType
import androidx.work.WorkInfo
import androidx.work.WorkManager
import androidx.work.testing.WorkManagerTestInitHelper
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Shadows.shadowOf
import org.robolectric.shadows.ShadowNetwork

@RunWith(AndroidJUnit4::class)
class BackgroundSyncTest {

    private val context = ApplicationProvider.getApplicationContext<Context>()

    @Test
    fun `edits keep exactly one flush queued, waiting for a network`() {
        WorkManagerTestInitHelper.initializeTestWorkManager(context, Configuration.Builder().build())
        val scheduler = WorkManagerSyncScheduler(context)
        repeat(3) { scheduler.scheduleFlush() }

        val queued = WorkManager.getInstance(context)
            .getWorkInfosForUniqueWork(WorkManagerSyncScheduler.UNIQUE_NAME).get()
            .filter { it.state != WorkInfo.State.CANCELLED }
        assertEquals(1, queued.size)
        assertEquals(WorkInfo.State.ENQUEUED, queued.single().state)
        assertEquals(NetworkType.CONNECTED, queued.single().constraints.requiredNetworkType)
    }

    @Test
    fun `only failures that may pass are tried again`() {
        assertEquals(Result.success(), SyncWorker.resultFor(SyncOutcome.Success, 0))
        assertEquals(Result.success(), SyncWorker.resultFor(SyncOutcome.NoSession, 0))
        assertEquals(Result.retry(), SyncWorker.resultFor(SyncOutcome.Offline, 50))
        val transient = SyncOutcome.Failed(SyncProblem.SERVER, canRetry = true)
        assertEquals(Result.retry(), SyncWorker.resultFor(transient, 0))
        assertEquals(Result.failure(), SyncWorker.resultFor(transient, 8))
        assertEquals(Result.failure(), SyncWorker.resultFor(transient.copy(canRetry = false), 0))
    }

    @Test
    fun `moving from Wi-Fi to cellular isn't going offline`() {
        val monitor = ConnectivityMonitor(context)
        val manager = context.getSystemService(ConnectivityManager::class.java)
        assertTrue("registered for the default network", monitor.callback in shadowOf(manager).networkCallbacks)

        val wifi: Network = ShadowNetwork.newInstance(1)
        val cellular: Network = ShadowNetwork.newInstance(2)
        monitor.callback.onAvailable(wifi)
        monitor.callback.onAvailable(cellular)
        monitor.callback.onLost(wifi)
        assertTrue(monitor.isConnected.value)
        monitor.callback.onLost(cellular)
        assertFalse(monitor.isConnected.value)
    }
}
