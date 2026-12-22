package com.pearsonmedia.lastlogged.di

import android.content.Context
import androidx.room.Room
import com.pearsonmedia.lastlogged.BuildConfig
import com.pearsonmedia.lastlogged.data.local.AppDatabase
import com.pearsonmedia.lastlogged.data.local.dao.CompletionLogDao
import com.pearsonmedia.lastlogged.data.local.dao.SyncDao
import com.pearsonmedia.lastlogged.data.local.dao.TrackerCategoryDao
import com.pearsonmedia.lastlogged.data.local.dao.TrackerItemDao
import com.pearsonmedia.lastlogged.data.repository.LocalChangeListener
import com.pearsonmedia.lastlogged.data.repository.TrackerQuota
import com.pearsonmedia.lastlogged.data.sync.SupabaseSyncRemote
import com.pearsonmedia.lastlogged.data.sync.SyncEngine
import com.pearsonmedia.lastlogged.data.sync.SyncRemote
import com.pearsonmedia.lastlogged.data.repository.TrackerEvents
import com.pearsonmedia.lastlogged.service.AnalyticsService
import com.pearsonmedia.lastlogged.service.CrashReportingService
import com.pearsonmedia.lastlogged.service.ErrorReporter
import com.pearsonmedia.lastlogged.service.AuthGateway
import com.pearsonmedia.lastlogged.service.EdgeFunctionsClient
import com.pearsonmedia.lastlogged.service.ProfileSender
import com.pearsonmedia.lastlogged.service.ReminderProfileService
import com.pearsonmedia.lastlogged.service.RevenueCatService
import com.pearsonmedia.lastlogged.service.SecureSessionManager
import com.pearsonmedia.lastlogged.service.SupabaseService
import com.pearsonmedia.lastlogged.service.SyncService
import com.pearsonmedia.lastlogged.service.SyncWorkScheduler
import com.pearsonmedia.lastlogged.service.WorkManagerSyncScheduler
import dagger.Binds
import dagger.Module
import dagger.Provides
import dagger.hilt.InstallIn
import dagger.hilt.android.qualifiers.ApplicationContext
import dagger.hilt.components.SingletonComponent
import io.github.jan.supabase.SupabaseClient
import io.github.jan.supabase.auth.Auth
import io.github.jan.supabase.auth.MemoryCodeVerifierCache
import io.github.jan.supabase.createSupabaseClient
import io.github.jan.supabase.logging.LogLevel
import io.github.jan.supabase.postgrest.Postgrest
import io.ktor.client.engine.okhttp.OkHttp
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import javax.inject.Qualifier
import javax.inject.Singleton

@Qualifier
@Retention(AnnotationRetention.BINARY)
annotation class ApplicationScope

@Module
@InstallIn(SingletonComponent::class)
object AppModule {

    @Provides
    @Singleton
    fun provideDatabase(@ApplicationContext context: Context): AppDatabase {
        return Room.databaseBuilder(
            context,
            AppDatabase::class.java,
            AppDatabase.NAME
        )
            // Explicit and exhaustive: no destructive fallback, so a missing
            // migration throws instead of dropping the user's tracker history.
            .addMigrations(*AppDatabase.MIGRATIONS)
            .build()
    }

    @Provides
    fun provideTrackerItemDao(db: AppDatabase): TrackerItemDao = db.trackerItemDao()

    @Provides
    fun provideCompletionLogDao(db: AppDatabase): CompletionLogDao = db.completionLogDao()

    @Provides
    fun provideTrackerCategoryDao(db: AppDatabase): TrackerCategoryDao = db.trackerCategoryDao()

    @Provides
    fun provideSyncDao(db: AppDatabase): SyncDao = db.syncDao()

    /** Work that must outlive the screen that started it. */
    @Provides
    @Singleton
    @ApplicationScope
    fun provideApplicationScope(): CoroutineScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    @Provides
    @Singleton
    fun provideSupabaseClient(@ApplicationContext context: Context): SupabaseClient = createSupabaseClient(
        supabaseUrl = BuildConfig.SUPABASE_URL,
        supabaseKey = BuildConfig.SUPABASE_ANON_KEY
    ) {
        // supabase-kt logs response bodies.
        defaultLogLevel = if (BuildConfig.DEBUG) LogLevel.INFO else LogLevel.NONE
        install(Auth) {
            sessionManager = SecureSessionManager.create(context)
            // The default writes to plain preferences. No flow here needs it to
            // outlive the process.
            codeVerifierCache = MemoryCodeVerifierCache()
        }
        install(Postgrest)
    }

    @Provides
    @Singleton
    fun provideSyncEngine(
        db: AppDatabase,
        remote: SyncRemote,
        analyticsService: AnalyticsService
    ): SyncEngine = SyncEngine(db, remote, onConflict = { analyticsService.trackSyncConflict() })

    @Provides
    @Singleton
    fun provideEdgeFunctionsClient(): EdgeFunctionsClient =
        EdgeFunctionsClient(BuildConfig.EDGE_FUNCTIONS_URL, OkHttp.create())
}

@Module
@InstallIn(SingletonComponent::class)
interface AppBindings {

    @Binds
    fun bindSyncRemote(impl: SupabaseSyncRemote): SyncRemote

    @Binds
    fun bindAuthGateway(impl: SupabaseService): AuthGateway

    @Binds
    fun bindSyncWorkScheduler(impl: WorkManagerSyncScheduler): SyncWorkScheduler

    @Binds
    fun bindLocalChangeListener(impl: SyncService): LocalChangeListener

    @Binds
    fun bindProfileSender(impl: ReminderProfileService): ProfileSender

    @Binds
    fun bindErrorReporter(impl: CrashReportingService): ErrorReporter

    @Binds
    fun bindTrackerEvents(impl: AnalyticsService): TrackerEvents

    @Binds
    fun bindTrackerQuota(impl: RevenueCatService): TrackerQuota
}
