import SwiftUI

/// What a form holds, compared the way saving would see it. Typing a space or
/// picking the same colour again is not an edit worth asking about.
enum FormDraft {
    struct Tracker: Equatable {
        let name: String
        let categoryId: UUID?
        /// Nil with the reminder off, whatever the hidden fields still hold.
        let reminder: ReminderInterval?
        let iconName: String

        init(name: String, categoryId: UUID?, hasReminder: Bool, reminder: ReminderInterval, iconName: String) {
            self.name = InputSanitizer.sanitizeTrackerName(name)
            self.categoryId = categoryId
            self.reminder = hasReminder ? reminder.clamped : nil
            self.iconName = iconName
        }
    }

    struct Log: Equatable {
        let completedAt: Date
        let notes: String

        init(completedAt: Date, notes: String) {
            self.completedAt = completedAt
            self.notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    struct Category: Equatable {
        let name: String
        let iconName: String
        let colorHex: String

        init(name: String, iconName: String, colorHex: String) {
            self.name = InputSanitizer.sanitizeCategoryName(name)
            self.iconName = iconName
            self.colorHex = colorHex.uppercased()
        }
    }

    /// Nothing counts as changed until the form has said what it started with.
    static func hasChanges<Draft: Equatable>(from original: Draft?, to current: Draft) -> Bool {
        original.map { $0 != current } ?? false
    }
}

extension View {
    /// With edits, the sheet can't be swiped away (it springs back), so nothing is
    /// lost by accident. Cancel buttons set `isAsking` to offer discarding.
    func confirmsDiscard(
        _ hasChanges: Bool, isAsking: Binding<Bool>, onDiscard: @escaping () -> Void
    ) -> some View {
        modifier(DiscardGuard(hasChanges: hasChanges, isAsking: isAsking, onDiscard: onDiscard))
    }
}

private struct DiscardGuard: ViewModifier {
    let hasChanges: Bool
    @Binding var isAsking: Bool
    let onDiscard: () -> Void

    func body(content: Content) -> some View {
        content
            .interactiveDismissDisabled(hasChanges)
            .confirmationDialog("Discard your changes?", isPresented: $isAsking, titleVisibility: .visible) {
                Button("Discard Changes", role: .destructive, action: onDiscard)
                Button("Keep Editing", role: .cancel) {}
            }
    }
}
