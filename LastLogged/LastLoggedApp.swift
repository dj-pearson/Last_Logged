import SwiftUI
import SwiftData

@main
struct LastLoggedApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @Environment(\.scenePhase) private var scenePhase
    @State private var store: AppStore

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

        ReminderPreferences.shared.importSettings(from: .standard)
        _store = State(initialValue: AppStore(
            url: LocalStore.sharedURL, open: Self.openStore, onOpen: Self.start
        ))
    }

    private static func openStore() throws -> ModelContainer {
        #if DEBUG
        if let demo = DemoMode.current { return try demo.makeContainer() }
        #endif
        return try LocalStore.makeContainer()
    }

    private static func start(with container: ModelContainer) {
        do {
            try TrackerStore.tidyAtLaunch(in: container.mainContext)
            try DataSeeder.seedDefaultCategoriesIfNeeded(modelContext: container.mainContext)
        } catch {
            AnalyticsService.shared.trackError("launch_tidy", error: error)
        }
        SupabaseService.shared.start(container: container)
        NotificationService.shared.start(container: container) {
            SupabaseService.shared.scheduleSync()
        }
    }

    var body: some Scene {
        WindowGroup {
            Group {
                switch store.state {
                case .ready(let container): ContentView().modelContainer(container)
                case .failed: RecoveryView(store: store)
                }
            }
            #if DEBUG
            .preferredColorScheme(DemoMode.current?.isDark == true ? .dark : nil)
            #endif
        }
        .commands { HomeCommands() }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .background { LiveActivityManager.shared.appDidEnterBackground() }
            if newPhase == .active {
                LiveActivityManager.shared.appDidBecomeActive()
                // The widget may have logged something while the app was away.
                NotificationCenter.default.post(name: .localDataDidChange, object: nil)
                SupabaseService.shared.syncNow()
            }
        }
    }
}
