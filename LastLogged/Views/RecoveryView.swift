import SwiftUI

/// Shown instead of the app when its database can't be opened.
struct RecoveryView: View {
    let store: AppStore
    @State private var isSharing = false
    @State private var isConfirmingReset = false

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Image(systemName: "externaldrive.badge.exclamationmark")
                    .font(.system(size: 56))
                    .foregroundStyle(UrgencyLevel.approaching.color)
                    .accessibilityHidden(true)
                Text("Your trackers can't be opened")
                    .font(.title2.bold())
                    .accessibilityAddTraits(.isHeader)
                Text("They're still on this device. Try again first: restarting the device or freeing up some space often helps. If it doesn't, save a copy and send it to support before you reset.")
                    .foregroundStyle(.secondary)
                if store.resetFailed {
                    Text("The reset didn't work. Restart your device and try again.")
                        .foregroundStyle(UrgencyLevel.overdue.color)
                }
                VStack(spacing: 4) {
                    if !store.files.isEmpty {
                        Button("Save a Copy of the Data") { isSharing = true }.frame(minHeight: 44)
                    }
                    Link("Contact Support", destination: AppLinks.support).frame(minHeight: 44)
                    Button("Reset Last Logged", role: .destructive) { isConfirmingReset = true }
                        .foregroundStyle(UrgencyLevel.overdue.color)
                        .frame(minHeight: 44)
                }
                .padding(.top, 8)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: 480)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 24)
            .padding(.top, 80)
        }
        .safeAreaInset(edge: .bottom) {
            VStack {
                Button { store.retry() } label: { Text("Try Again").frame(maxWidth: .infinity) }
                    .buttonStyle(.primary)
            }
            .frame(maxWidth: 480)
            .padding(.horizontal, 24)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity)
            .background(.background)
        }
        .sheet(isPresented: $isSharing) { ShareSheet(urls: store.files) }
        .confirmationDialog("Reset Last Logged?", isPresented: $isConfirmingReset, titleVisibility: .visible) {
            Button("Delete Everything on This Device", role: .destructive) { store.reset() }
        } message: {
            Text("This deletes every tracker and log on this device. If you have an account, what was backed up comes back when you sign in again.")
        }
    }
}
