import SwiftUI

struct WidgetPromptView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                Image(systemName: "square.grid.2x2")
                    .font(.system(size: 56))
                    .foregroundStyle(Color.accentColor)
                    .accessibilityHidden(true)
                    .padding(.top, 48)
                VStack(spacing: 8) {
                    Text("Add the Widget")
                        .font(.title2.bold())
                        .accessibilityAddTraits(.isHeader)
                    Text("See what's due and log it from your Home Screen.")
                        .foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.center)
                WidgetSteps()
            }
            .padding(.horizontal, 24)
        }
        .safeAreaInset(edge: .bottom) {
            Button { dismiss() } label: { Text("Got It").frame(maxWidth: .infinity) }
                .buttonStyle(.primary)
                .padding(.horizontal, 24)
                .padding(.vertical, 8)
                .background(.background)
        }
        .presentationDetents([.medium, .large])
    }
}

/// How to add a widget. Also the last page of onboarding.
struct WidgetSteps: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            row(1, "Touch and hold an empty spot on your Home Screen")
            // iOS 18 moved Add Widget into an Edit menu. Before that it was a + button.
            if #available(iOS 18, *) {
                row(2, "Tap Edit, then Add Widget")
            } else {
                row(2, "Tap the + button in the top-left corner")
            }
            row(3, "Search for Last Logged")
            row(4, "Pick a size and tap Add Widget")
            Text("The small widget is free. Medium, large and Lock Screen widgets need Premium.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ step: Int, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text(step, format: .number)
                .font(.headline)
                .foregroundStyle(Color.accentColor)
                .frame(minWidth: 24)
            Text(text)
        }
        .accessibilityElement(children: .combine)
    }
}

#Preview {
    WidgetPromptView()
}
