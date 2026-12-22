package com.pearsonmedia.lastlogged.service

import kotlinx.coroutines.flow.MutableStateFlow

class FakeAuth(initial: AuthState = AuthState.SignedOut) : AuthGateway {
    override val authState = MutableStateFlow(initial)
    var refreshResult = RefreshResult.REFRESHED
    var refreshes = 0
    var token: String? = "token-1"
    val termsSubmittedFor = mutableListOf<String>()

    override suspend fun accessToken() = token

    override suspend fun refreshSession(): RefreshResult {
        refreshes++
        if (refreshResult == RefreshResult.REFRESHED) token = "token-${refreshes + 1}"
        if (refreshResult == RefreshResult.EXPIRED) authState.value = AuthState.SignedOut
        return refreshResult
    }

    override suspend fun endSession() {
        authState.value = AuthState.SignedOut
    }

    val profiles = mutableListOf<ReminderProfile>()
    var profileFailure: Exception? = null

    override suspend fun updateReminderProfile(authId: String, profile: ReminderProfile) {
        profileFailure?.let { throw it }
        profiles += profile
    }

    override suspend fun submitPendingTermsAgreement(authId: String) {
        termsSubmittedFor += authId
    }
}
