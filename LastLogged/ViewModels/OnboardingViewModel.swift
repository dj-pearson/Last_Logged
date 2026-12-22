import Foundation
import SwiftData

@MainActor
@Observable
final class OnboardingViewModel {
    struct StarterGroup: Identifiable {
        let category: TrackerCategory
        let starters: [TemplateItem]
        var id: UUID { category.id }
    }

    var currentPage = 0
    var hasFailedToSave = false
    private(set) var groups: [StarterGroup] = []
    private(set) var selectedIds: Set<UUID> = []

    @ObservationIgnored private let modelContext: ModelContext
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let isPremium: () -> Bool

    init(
        modelContext: ModelContext,
        defaults: UserDefaults = .standard,
        isPremium: @escaping () -> Bool = { RevenueCatService.shared.isPremium }
    ) {
        self.modelContext = modelContext
        self.defaults = defaults
        self.isPremium = isPremium
        loadStarters()
    }

    private func loadStarters() {
        do {
            // Normally done at launch. Repeated here because without categories this
            // screen would be empty.
            try DataSeeder.seedDefaultCategoriesIfNeeded(modelContext: modelContext)
            groups = try modelContext.fetch(TrackerStore.liveCategories()).compactMap { category in
                let starters = CategoryTemplates.templates(for: category.name)
                return starters.isEmpty ? nil : StarterGroup(category: category, starters: starters)
            }
        } catch {
            AnalyticsService.shared.trackError("onboarding_load", error: error)
        }
    }

    // MARK: - Picking starters

    /// How many can be picked, or nil for no limit.
    var limit: Int? { FreeTierLimits.room(active: 0, isPremium: isPremium()) }

    func isSelected(_ starter: TemplateItem) -> Bool { selectedIds.contains(starter.id) }

    func canToggle(_ starter: TemplateItem) -> Bool {
        isSelected(starter) || limit.map { selectedIds.count < $0 } ?? true
    }

    func toggle(_ starter: TemplateItem) {
        guard canToggle(starter) else { return }
        if selectedIds.remove(starter.id) == nil {
            selectedIds.insert(starter.id)
            AnalyticsService.shared.trackStarterPicked()
        }
    }

    // MARK: - Finishing

    /// The account brings its own trackers, so no starters are created.
    func continueWithExistingAccount() {
        guard SupabaseService.shared.isSignedIn else { return }
        finish()
    }

    func completeOnboarding() {
        let new = groups.flatMap { group in
            group.starters.filter(isSelected).map { starter in
                TrackerStore.NewTracker(
                    name: starter.name,
                    categoryId: group.category.id,
                    reminderIntervalDays: starter.reminderIntervalDays,
                    iconName: starter.iconName
                )
            }
        }
        do {
            try TrackerStore.createTrackers(new, isPremium: isPremium(), in: modelContext)
            try modelContext.save()
        } catch {
            modelContext.rollback()
            AnalyticsService.shared.trackError("onboarding_save", error: error)
            hasFailedToSave = true
            return
        }
        SupabaseService.shared.localDataChanged()
        // The last page explained the widget. Home needn't do it again.
        defaults.set(true, forKey: "widgetPromptDismissed")
        finish()
    }

    /// They can be added from Home later, which is better than being stuck here.
    func skipStarters() { finish() }

    private func finish() {
        defaults.set(true, forKey: "onboardingCompleted")
        AnalyticsService.shared.trackOnboardingCompleted()
    }
}
