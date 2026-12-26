package com.pearsonmedia.lastlogged.service

import android.content.Context
import com.pearsonmedia.lastlogged.data.local.AppDatabase
import com.pearsonmedia.lastlogged.data.repository.DefaultCategories
import com.pearsonmedia.lastlogged.data.sync.SyncEngine
import com.pearsonmedia.lastlogged.di.ApplicationScope
import com.pearsonmedia.lastlogged.util.DataExporter
import dagger.hilt.android.qualifiers.ApplicationContext
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import javax.inject.Inject
import javax.inject.Singleton

sealed interface SignOutResult {
    data object SignedOut : SignOutResult

    /** Nothing was changed. Signing out anyway would lose these. */
    data class UnsyncedChanges(val count: Int) : SignOutResult
}

/**
 * Everything that has to happen when the account on this phone changes: who
 * purchases, push messages and analytics belong to, and whose data is on disk.
 */
@Singleton
class AccountService @Inject constructor(
    private val auth: AuthGateway,
    private val db: AppDatabase,
    private val engine: SyncEngine,
    private val syncService: SyncService,
    private val edgeFunctions: EdgeFunctionsClient,
    private val pushTokenService: PushTokenService,
    private val revenueCatService: RevenueCatService,
    private val notificationService: NotificationService,
    private val analyticsService: AnalyticsService,
    private val secureStorageService: SecureStorageService,
    private val widgetUpdater: WidgetUpdater,
    @ApplicationContext private val context: Context,
    @ApplicationScope private val scope: CoroutineScope
) {
    private var identifiedAuthId: String? = null

    /** Call once at startup. Covers sign-in, a restored session and an expired one. */
    fun start() {
        scope.launch {
            auth.authState.collect { state ->
                when (state) {
                    is AuthState.SignedIn -> if (identifiedAuthId != state.authId) {
                        identifiedAuthId = state.authId
                        onSignedIn(state.authId)
                    }
                    AuthState.SignedOut -> {
                        identifiedAuthId = null
                        analyticsService.identify(null)
                    }
                    AuthState.Loading, AuthState.Unreachable -> Unit
                }
            }
        }
    }

    private suspend fun onSignedIn(authId: String) {
        // The first sync replaces the rows of an account whose session had ended. Its last
        // export has to go as well.
        val owner = db.syncDao().getState()?.ownerAuthId
        if (owner != null && owner != authId) deleteExports()
        analyticsService.identify(authId)
        revenueCatService.identifyUser(authId)
        // Separate jobs, so a slow request can't hold up the next account change.
        scope.launch { auth.submitPendingTermsAgreement(authId) }
        scope.launch { pushTokenService.register() }
        syncService.syncOnForeground()
    }

    /** Rows of an account whose session has ended that another sign-in would remove. */
    suspend fun unsyncedChangesAtRisk(): Int {
        if (auth.authState.value != AuthState.SignedOut) return 0
        if (db.syncDao().getState()?.ownerAuthId == null) return 0
        return db.syncDao().countUnsynced()
    }

    /**
     * Uploads what's waiting, then removes the account from this phone. Returns
     * [SignOutResult.UnsyncedChanges] without touching anything when some changes
     * couldn't be uploaded, unless [discardUnsynced] is set.
     */
    suspend fun signOut(discardUnsynced: Boolean = false): SignOutResult =
        finishing { uploadAndSignOut(discardUnsynced) }

    /**
     * Runs [block] to its end even if the screen that asked goes away. Stopping between the
     * server and the phone would leave the old account's data here with nobody signed in.
     */
    private suspend fun <T> finishing(block: suspend () -> T): T = scope.async { block() }.await()

    private suspend fun uploadAndSignOut(discardUnsynced: Boolean): SignOutResult {
        if (!discardUnsynced && db.syncDao().countUnsynced() > 0) syncService.syncNow()

        return syncService.withSyncPaused {
            val unsynced = db.syncDao().countUnsynced()
            if (unsynced > 0 && !discardUnsynced) {
                return@withSyncPaused SignOutResult.UnsyncedChanges(unsynced)
            }
            pushTokenService.unregister()
            auth.endSession()
            removeLocalAccount()
            SignOutResult.SignedOut
        }
    }

    /**
     * Deletes the account on the server and, only once that has succeeded,
     * everything about it on this phone.
     */
    suspend fun deleteAccount(): DeleteAccountResult = finishing { deleteEverywhere() }

    private suspend fun deleteEverywhere(): DeleteAccountResult = syncService.withSyncPaused {
        var result = requestDeletion()
        if (result == DeleteAccountResult.UNAUTHORIZED && auth.refreshSession() == RefreshResult.REFRESHED) {
            result = requestDeletion()
        }
        if (result != DeleteAccountResult.DELETED) return@withSyncPaused result

        analyticsService.trackAccountDeleted()
        pushTokenService.forgetToken()
        auth.endSession()
        secureStorageService.clearAll()
        removeLocalAccount()
        DeleteAccountResult.DELETED
    }

    private suspend fun requestDeletion(): DeleteAccountResult {
        if (!edgeFunctions.isConfigured) return DeleteAccountResult.NOT_CONFIGURED
        val token = auth.accessToken() ?: return DeleteAccountResult.UNAUTHORIZED
        return edgeFunctions.deleteAccount(token)
    }

    private suspend fun deleteExports() {
        withContext(Dispatchers.IO) { DataExporter.directory(context).deleteRecursively() }
    }

    private suspend fun removeLocalAccount() {
        engine.wipe()
        secureStorageService.remove(ReminderProfileService.KEY_SENT)
        DefaultCategories.seed(db)
        deleteExports()
        notificationService.cancelAllNotifications()
        revenueCatService.onSignOut()
        analyticsService.identify(null)
        widgetUpdater.refresh()
    }
}
