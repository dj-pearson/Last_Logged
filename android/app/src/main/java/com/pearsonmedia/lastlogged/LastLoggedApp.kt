package com.pearsonmedia.lastlogged

import android.app.Application
import com.pearsonmedia.lastlogged.service.AccountService
import com.pearsonmedia.lastlogged.service.AnalyticsService
import com.pearsonmedia.lastlogged.service.CrashReportingService
import com.pearsonmedia.lastlogged.service.PushTokenService
import com.pearsonmedia.lastlogged.service.ReminderScheduler
import com.pearsonmedia.lastlogged.service.RevenueCatService
import com.pearsonmedia.lastlogged.service.WidgetUpdater
import com.pearsonmedia.lastlogged.di.ApplicationScope
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.launch
import dagger.hilt.android.HiltAndroidApp
import javax.inject.Inject

@HiltAndroidApp
class LastLoggedApp : Application() {

    @Inject lateinit var revenueCatService: RevenueCatService
    @Inject lateinit var pushTokenService: PushTokenService
    @Inject lateinit var analyticsService: AnalyticsService
    @Inject lateinit var accountService: AccountService
    @Inject lateinit var reminderScheduler: ReminderScheduler
    @Inject lateinit var widgetUpdater: WidgetUpdater
    @Inject @ApplicationScope lateinit var scope: CoroutineScope
    @Inject lateinit var crashReportingService: CrashReportingService

    override fun onCreate() {
        super.onCreate()
        // First, so a crash during the rest of startup is still reported.
        crashReportingService.configure()
        analyticsService.configure()
        revenueCatService.configure()
        pushTokenService.initialize()
        // After RevenueCat, so a restored session is tied to its purchases.
        accountService.start()
        reminderScheduler.start()
        // The plan decides which widget sizes show trackers.
        scope.launch { revenueCatService.isPremium.drop(1).collect { widgetUpdater.refresh() } }
    }
}
