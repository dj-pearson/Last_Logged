import SwiftUI

/// Shown once before the system's own question, which can't be asked twice.
struct ReminderOfferView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var isAsking = false

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Image(systemName: "bell.badge")
                    .font(.system(size: 56))
                    .foregroundStyle(Color.accentColor)
                    .accessibilityHidden(true)
                    .padding(.top, 48)

                Text("Get a reminder when it's due?")
                    .font(.title2.bold())
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)

                Text("Last Logged can notify you on the day a tracker is due, and again if you haven't logged it. You can turn off any tracker, or all of them, whenever you like.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 24)
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 4) {
                Button {
                    isAsking = true
                    Task {
                        await NotificationService.shared.requestAccess()
                        dismiss()
                    }
                } label: {
                    Text("Turn On Reminders")
                        .fontWeight(.semibold)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.primary)
                .disabled(isAsking)

                Button("Not Now") { dismiss() }
                    .frame(minHeight: 44)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 8)
            .background(.background)
        }
        .presentationDetents([.medium, .large])
    }
}

#Preview {
    ReminderOfferView()
}
