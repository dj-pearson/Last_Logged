import AppIntents
import Foundation

enum WidgetContent: String, AppEnum {
    case everything, category, tracker

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Content"
    static let caseDisplayRepresentations: [WidgetContent: DisplayRepresentation] = [
        .everything: "Most Overdue",
        .category: "One Category",
        .tracker: "One Tracker",
    ]
}

/// What appears under Edit Widget.
struct WidgetSettingsIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Last Logged"
    static let description = IntentDescription("Choose which trackers the widget shows.")

    @Parameter(title: "Show", default: .everything)
    var content: WidgetContent

    @Parameter(title: "Category")
    var category: CategoryEntity?

    @Parameter(title: "Tracker")
    var tracker: TrackerEntity?

    static var parameterSummary: some ParameterSummary {
        Switch(\.$content) {
            Case(.category) {
                Summary {
                    \.$content
                    \.$category
                }
            }
            Case(.tracker) {
                Summary {
                    \.$content
                    \.$tracker
                }
            }
            DefaultCase {
                Summary { \.$content }
            }
        }
    }

    /// nil while a category or tracker is still to be picked.
    var scope: WidgetDataProvider.Scope? {
        switch content {
        case .everything: return .all
        case .category: return category.map { .category($0.id) }
        case .tracker: return tracker.map { .tracker($0.id) }
        }
    }
}
