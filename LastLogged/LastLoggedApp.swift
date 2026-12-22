import SwiftUI
import SwiftData

@main
struct LastLoggedApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @Environment(\.scenePhase) private var scenePhase
    let modelContainer: ModelContainer

    init() {
        AppSecrets.validate()

        // First thing after secrets: a crash during the rest of init should
        // still be reported.
        CrashReportingService.configure()

        // The sync cursor moved into the database. A leftover Keychain copy would
        // only survive to confuse someone.
        KeychainService.delete(forKey: "com.pearsonmedia.lastlogged.lastSyncTimestamp")
        KeychainService.migrateBoolFromUserDefaults(key: "isPremium")

        AnalyticsService.shared.configure()
        RevenueCatService.shared.configure()

        do {
            modelContainer = try LocalStore.makeContainer()
        } catch {
            fatalError("Failed to initialize ModelContainer: \(error)")
        }

        do {
            try TrackerStore.tidyAtLaunch(in: modelContainer.mainContext)
            try DataSeeder.seedDefaultCategoriesIfNeeded(modelContext: modelContainer.mainContext)
        } catch {
            AnalyticsService.shared.trackError("launch_tidy", error: error)
        }
        ReminderPreferences.shared.importSettings(from: .standard)
        SupabaseService.shared.start(container: modelContainer)
        NotificationService.shared.start(container: modelContainer) {
            SupabaseService.shared.scheduleSync()
        }
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        .modelContainer(modelContainer)
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                // The widget may have logged something while the app was away.
                NotificationCenter.default.post(name: .localDataDidChange, object: nil)
                SupabaseService.shared.syncNow()
            }
        }
    }
}
