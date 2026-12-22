package com.pearsonmedia.lastlogged.service

import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage
import com.pearsonmedia.lastlogged.R
import com.pearsonmedia.lastlogged.util.DeepLinks
import dagger.hilt.android.AndroidEntryPoint
import javax.inject.Inject

/**
 * Called only while the app is in the foreground for messages that carry a
 * notification, which the server's all do. In the background the system shows them and
 * a tap opens [com.pearsonmedia.lastlogged.ui.MainActivity] with the data as extras;
 * [DeepLinks.parse] reads both.
 */
@AndroidEntryPoint
class LastLoggedMessagingService : FirebaseMessagingService() {

    @Inject lateinit var pushTokenService: PushTokenService
    @Inject lateinit var notificationService: NotificationService

    override fun onNewToken(token: String) {
        super.onNewToken(token)
        pushTokenService.onNewToken(token)
    }

    override fun onMessageReceived(message: RemoteMessage) {
        val body = message.notification?.body ?: message.data["body"] ?: return
        val title = message.notification?.title ?: message.data["title"] ?: getString(R.string.app_name)
        notificationService.showMessage(title, body, DeepLinks.fromMessage(message.data))
    }
}
