package com.pearsonmedia.lastlogged.service

import android.content.Context
import androidx.work.BackoffPolicy
import androidx.work.Constraints
import androidx.work.CoroutineWorker
import androidx.work.ExistingWorkPolicy
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import dagger.hilt.EntryPoint
import dagger.hilt.InstallIn
import dagger.hilt.android.EntryPointAccessors
import dagger.hilt.android.qualifiers.ApplicationContext
import dagger.hilt.components.SingletonComponent
import java.util.concurrent.TimeUnit
import javax.inject.Inject
import javax.inject.Singleton

/** Books a sync that survives the process being killed. */
interface SyncWorkScheduler {
    fun scheduleFlush()
}

@Singleton
class WorkManagerSyncScheduler @Inject constructor(
    @ApplicationContext private val context: Context
) : SyncWorkScheduler {

    override fun scheduleFlush() {
        val request = OneTimeWorkRequestBuilder<SyncWorker>()
            .setConstraints(Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build())
            // The in-process sync normally gets there first; this is the fallback.
            .setInitialDelay(INITIAL_DELAY_SECONDS, TimeUnit.SECONDS)
            .setBackoffCriteria(BackoffPolicy.EXPONENTIAL, BACKOFF_SECONDS, TimeUnit.SECONDS)
            .build()
        WorkManager.getInstance(context)
            .enqueueUniqueWork(UNIQUE_NAME, ExistingWorkPolicy.REPLACE, request)
    }

    companion object {
        const val UNIQUE_NAME = "sync_flush"
        private const val INITIAL_DELAY_SECONDS = 15L
        private const val BACKOFF_SECONDS = 30L
    }
}

@EntryPoint
@InstallIn(SingletonComponent::class)
interface SyncWorkerEntryPoint {
    fun syncService(): SyncService
}

class SyncWorker(context: Context, params: WorkerParameters) : CoroutineWorker(context, params) {

    override suspend fun doWork(): Result = resultFor(
        outcome = EntryPointAccessors
            .fromApplication(applicationContext, SyncWorkerEntryPoint::class.java)
            .syncService()
            .flush(),
        attempt = runAttemptCount
    )

    companion object {
        /** Gives up after about four hours; the next edit or app start books a new one. */
        private const val MAX_ATTEMPTS = 8

        internal fun resultFor(outcome: SyncOutcome, attempt: Int): Result = when (outcome) {
            SyncOutcome.Success, SyncOutcome.NoSession -> Result.success()
            SyncOutcome.Offline -> Result.retry()
            is SyncOutcome.Failed ->
                if (outcome.canRetry && attempt < MAX_ATTEMPTS) Result.retry() else Result.failure()
        }
    }
}
