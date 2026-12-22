package com.pearsonmedia.lastlogged.service

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import com.pearsonmedia.lastlogged.util.AppLog
import dagger.hilt.android.qualifiers.ApplicationContext
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import javax.inject.Inject
import javax.inject.Singleton

/**
 * Follows the default network, the one requests really use. Watching every
 * network instead reports "offline" when Wi-Fi drops while cellular carries on.
 */
@Singleton
class ConnectivityMonitor @Inject constructor(
    @ApplicationContext context: Context
) {
    private val connectivityManager = context.getSystemService(ConnectivityManager::class.java)

    private val _isConnected = MutableStateFlow(connectivityManager.activeNetwork != null)
    val isConnected: StateFlow<Boolean> = _isConnected.asStateFlow()

    internal val callback = object : ConnectivityManager.NetworkCallback() {
        private var current: Network? = null

        @Synchronized
        override fun onAvailable(network: Network) {
            current = network
            _isConnected.value = true
        }

        @Synchronized
        override fun onLost(network: Network) {
            // A late "lost" for the network we already moved off.
            if (current != null && current != network) return
            current = null
            _isConnected.value = false
        }
    }

    init {
        try {
            connectivityManager.registerDefaultNetworkCallback(callback)
        } catch (e: RuntimeException) {
            // Some devices refuse once too many callbacks are registered. Assume
            // online: a request that fails is handled anyway.
            AppLog.w("ConnectivityMonitor", "Can't watch the network", e)
            _isConnected.value = true
        }
    }
}
