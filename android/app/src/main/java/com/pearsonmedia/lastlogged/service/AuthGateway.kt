package com.pearsonmedia.lastlogged.service

import kotlinx.coroutines.flow.StateFlow

sealed interface AuthState {
    /** The stored session hasn't been read yet. */
    data object Loading : AuthState

    data class SignedIn(val authId: String, val email: String?) : AuthState

    /** There is a session, but it couldn't be refreshed because the server can't be reached. */
    data object Unreachable : AuthState

    data object SignedOut : AuthState
}

enum class RefreshResult { REFRESHED, EXPIRED, UNREACHABLE }

/** The session as sync and account handling see it. */
interface AuthGateway {
    val authState: StateFlow<AuthState>

    suspend fun accessToken(): String?

    /** On [RefreshResult.EXPIRED] the dead session is dropped and [authState] becomes SignedOut. */
    suspend fun refreshSession(): RefreshResult

    /** Ends this device's session only. Succeeds offline. */
    suspend fun endSession()

    /** Sends the terms agreement given before a Google sign-in, if it's still waiting. */
    suspend fun submitPendingTermsAgreement(authId: String)

    /** Writes the reminder settings to the account's own profile row, or throws. */
    suspend fun updateReminderProfile(authId: String, profile: ReminderProfile)
}
