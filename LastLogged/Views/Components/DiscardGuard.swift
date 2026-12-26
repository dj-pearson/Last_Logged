import SwiftUI
import UIKit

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
    /// With edits, a swipe down asks before it throws them away. Cancel buttons
    /// set `isAsking` themselves.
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
            .background {
                DismissAttemptObserver { if hasChanges { isAsking = true } }
                    .frame(width: 0, height: 0)
                    .accessibilityHidden(true)
            }
            .confirmationDialog("Discard your changes?", isPresented: $isAsking, titleVisibility: .visible) {
                Button("Discard Changes", role: .destructive, action: onDiscard)
                Button("Keep Editing", role: .cancel) {}
            }
    }
}

/// SwiftUI has no word for a swipe down that `interactiveDismissDisabled` stopped.
/// UIKit tells the sheet's delegate, so this stands in front of SwiftUI's own
/// delegate and passes everything on to it.
private struct DismissAttemptObserver: UIViewControllerRepresentable {
    let onAttempt: () -> Void

    func makeUIViewController(context: Context) -> Controller { Controller() }

    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.onAttempt = onAttempt
    }

    final class Controller: UIViewController, UIAdaptivePresentationControllerDelegate {
        var onAttempt: () -> Void = {}
        /// Read by the Objective-C runtime from `responds(to:)`, always on the main thread.
        nonisolated(unsafe) private weak var original: (any UIAdaptivePresentationControllerDelegate)?
        private weak var observed: UIPresentationController?

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            // Only once on screen: asking earlier can make a presentation controller.
            guard let sheet = presentationController, sheet !== observed, sheet.delegate !== self else { return }
            original = sheet.delegate
            sheet.delegate = self
            observed = sheet
        }

        func presentationControllerDidAttemptToDismiss(_ presentationController: UIPresentationController) {
            onAttempt()
            original?.presentationControllerDidAttemptToDismiss?(presentationController)
        }

        func presentationControllerShouldDismiss(_ presentationController: UIPresentationController) -> Bool {
            original?.presentationControllerShouldDismiss?(presentationController) ?? true
        }

        func presentationControllerWillDismiss(_ presentationController: UIPresentationController) {
            original?.presentationControllerWillDismiss?(presentationController)
        }

        func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
            original?.presentationControllerDidDismiss?(presentationController)
        }

        // Anything else SwiftUI's delegate answers, it still answers.
        override func responds(to selector: Selector!) -> Bool {
            super.responds(to: selector) || (original?.responds(to: selector) ?? false)
        }

        override func forwardingTarget(for selector: Selector!) -> Any? {
            original?.responds(to: selector) == true ? original : super.forwardingTarget(for: selector)
        }
    }
}
