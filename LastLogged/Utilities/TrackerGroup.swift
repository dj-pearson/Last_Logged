import Foundation

/// Trackers under one heading on Home.
struct TrackerGroup: Identifiable {
    /// nil for trackers whose category no longer exists, for example because it was
    /// deleted on another phone.
    let category: TrackerCategory?
    let items: [TrackerItem]

    var id: UUID? { category?.id }

    /// Every tracker ends up in exactly one group. Empty categories are left out.
    static func groups(of items: [TrackerItem], in categories: [TrackerCategory]) -> [TrackerGroup] {
        var remaining = Dictionary(grouping: items, by: \.categoryId)
        var groups = categories.compactMap { category in
            remaining.removeValue(forKey: category.id).map { TrackerGroup(category: category, items: $0) }
        }
        let homeless = remaining.values.joined().sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        if !homeless.isEmpty { groups.append(TrackerGroup(category: nil, items: homeless)) }
        return groups
    }
}
