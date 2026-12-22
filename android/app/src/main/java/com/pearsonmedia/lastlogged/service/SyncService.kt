package com.pearsonmedia.lastlogged.service

import com.pearsonmedia.lastlogged.data.local.dao.SyncDao
import com.pearsonmedia.lastlogged.data.local.entity.SyncStatus
import com.pearsonmedia.lastlogged.data.repository.LocalChangeListener
import com.pearsonmedia.lastlogged.data.sync.SyncEngine
import com.pearsonmedia.lastlogged.data.sync.SyncException
import com.pearsonmedia.lastlogged.data.sync.SyncReport
import com.pearsonmedia.lastlogged.di.ApplicationScope
import com.pearsonmedia.lastlogged.util.AppLog
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.flow.filter
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withTimeoutOrNull
import javax.inject.Inject
import javax.inject.Singleton

enum class SyncProblem { NO_RESPONSE, SERVER }

sealed interface SyncOutcome {
    data object Success : SyncOutcome

    /** Nobody is signed in. A normal state, not an error. */
    data object NoSession : SyncOutcome

    data object Offline : SyncOutcome

    data class Failed(val problem: SyncProblem, val canRetry: Boolean) : SyncOutcome
}

/** Everything Settings and Home show about sync. */
data class SyncUiState(
    val isSyncing: Boolean = false,
    val isOffline: Boolean = false,
    val lastSyncedAt: Long? = null,
    val problem: SyncProblem? = null,
    /** Changes that still have to be uploaded. */
    val pendingCount: Int = 0,
    /** Changes the server refused. They go out again only when edited or retried. */
    val rejectedCount: Int = 0,
    /** This phone holds an account's data but its session has ended. */
    val sessionExpired: Boolean = false
)

/**
 * Decides when to sync and runs [SyncEngine] one pass at a time.
 */
@Singleton
class SyncService @Inject constructor(
    private val engine: SyncEngine,
    private val syncDao: SyncDao,
    private val auth: AuthGateway,
    private val connectivity: ConnectivityMonitor,
    private val workScheduler: SyncWorkScheduler,
    private val widgetUpdater: WidgetUpdater,
    @ApplicationScope private val scope: CoroutineScope,
    private val errors: ErrorReporter = ErrorReporter.None,
    private val profile: ProfileSender = ProfileSender.None
) : LocalChangeListener {

    companion object {
        private const val TAG = "SyncService"
        const val DEBOUNCE_MS = 2_000L
        private const val SESSION_LOAD_TIMEOUT_MS = 10_000L
    }

    private val mutex = Mutex()
    private var debounceJob: Job? = null

    private val isSyncing = MutableStateFlow(false)
    private val problem = MutableStateFlow<SyncProblem?>(null)

    val uiState: StateFlow<SyncUiState> = combine(
        combine(isSyncing, problem, connectivity.isConnected, ::Triple),
        syncDao.observeState(),
        syncDao.observeCount(SyncStatus.PENDING),
        syncDao.observeCount(SyncStatus.REJECTED),
        auth.authState
    ) { (syncing, problem, connected), state, pending, rejected, authState ->
        SyncUiState(
            isSyncing = syncing,
            isOffline = !connected,
            lastSyncedAt = state?.lastSyncedAt,
            problem = problem,
            pendingCount = pending,
            rejectedCount = rejected,
            sessionExpired = state?.ownerAuthId != null && authState == AuthState.SignedOut
        )
    }.stateIn(scope, SharingStarted.Eagerly, SyncUiState())

    init {
        scope.launch {
            connectivity.isConnected.drop(1).distinctUntilChanged().filter { it }.collect { requestSync() }
        }
    }

    /** Called after every repository write, and when a setting the server needs changes. */
    override fun onLocalChange() {
        scope.launch {
            // Anonymous data has nowhere to go. The owner is checked rather than the
            // session, which may not have loaded yet when a widget wakes the app.
            if (syncDao.getState()?.ownerAuthId == null) return@launch
            workScheduler.scheduleFlush()
            requestSync()
        }
    }

    /** Syncs once things have been quiet for [DEBOUNCE_MS]. Never cancels a running pass. */
    @Synchronized
    fun requestSync() {
        debounceJob?.cancel()
        debounceJob = scope.launch {
            delay(DEBOUNCE_MS)
            scope.launch { syncNow() }
        }
    }

    fun syncOnForeground() {
        scope.launch { syncNow() }
    }

    /**
     * Runs a pass and waits for it. The pass belongs to the application scope, so
     * a caller that goes away doesn't stop it halfway.
     */
    suspend fun syncNow(): SyncOutcome = scope.async { mutex.withLock { runPass() } }.await()

    /**
     * False when an account on this phone may hold rows it has never read, and couldn't read
     * now. Nothing done here, such as clearing everything, could reach those.
     */
    suspend fun hasReadAccount(): Boolean {
        val session = auth.authState.value
        val state = syncDao.getState()
        if (session == AuthState.SignedOut && state?.ownerAuthId == null) return true
        val isOwner = session !is AuthState.SignedIn || session.authId == state?.ownerAuthId
        if (isOwner && state?.lastSyncedAt != null) return true
        return syncNow() == SyncOutcome.Success
    }

    /** For the background worker: waits for the stored session to load first. */
    suspend fun flush(): SyncOutcome {
        withTimeoutOrNull(SESSION_LOAD_TIMEOUT_MS) { auth.authState.first { it != AuthState.Loading } }
        return syncNow()
    }

    /** The Retry button: also gives refused rows another go. */
    suspend fun retry(): SyncOutcome {
        syncDao.requeueCategories(all = false)
        syncDao.requeueItems(all = false)
        syncDao.requeueLogs(all = false)
        return syncNow()
    }

    /** Runs [block] with no pass in progress and none able to start. */
    suspend fun <T> withSyncPaused(block: suspend () -> T): T = mutex.withLock { block() }

    private suspend fun runPass(): SyncOutcome {
        val session = when (val state = auth.authState.value) {
            is AuthState.SignedIn -> state
            AuthState.Unreachable, AuthState.Loading -> return SyncOutcome.Offline
            AuthState.SignedOut -> return SyncOutcome.NoSession
        }
        if (!connectivity.isConnected.value) return SyncOutcome.Offline

        isSyncing.value = true
        return try {
            val report = syncRefreshingOnce(session.authId)
            problem.value = null
            if (report.pulled > 0) widgetUpdater.refresh()
            profile.send(session.authId)
            SyncOutcome.Success
        } catch (e: SyncException) {
            fail(e)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            errors.capture(e, "sync")
            problem.value = SyncProblem.SERVER
            SyncOutcome.Failed(SyncProblem.SERVER, canRetry = false)
        } finally {
            isSyncing.value = false
        }
    }

    /** An expired access token gets one refresh and one more pass. */
    private suspend fun syncRefreshingOnce(authId: String): SyncReport = try {
        engine.sync(authId)
    } catch (e: SyncException) {
        if (!e.isUnauthorized) throw e
        when (auth.refreshSession()) {
            RefreshResult.REFRESHED -> engine.sync(authId)
            RefreshResult.UNREACHABLE -> throw SyncException(null, null, "Couldn't refresh the session", e)
            RefreshResult.EXPIRED -> throw e
        }
    }

    private fun fail(e: SyncException): SyncOutcome {
        AppLog.w(TAG, "Sync failed", e)
        if (e.isUnauthorized && auth.authState.value == AuthState.SignedOut) {
            // Shown as "session expired", which says what to do about it.
            problem.value = null
            return SyncOutcome.NoSession
        }
        val kind = if (e.status == null) SyncProblem.NO_RESPONSE else SyncProblem.SERVER
        problem.value = kind
        // Being offline or a busy server fixes itself. A refused request doesn't.
        if (!e.isTransient) errors.capture(e, "sync")
        return SyncOutcome.Failed(kind, e.isTransient)
    }
}
