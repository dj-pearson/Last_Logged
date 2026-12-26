import SwiftUI

/// The one filled button on a screen. The system's prominent style keeps white text
/// on the pale accent used in dark mode, which can't be read; this one swaps to black.
struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .fontWeight(.semibold)
            .multilineTextAlignment(.center)
            .foregroundStyle(Color(.systemBackground))
            .padding(.horizontal, 20)
            .frame(minHeight: 50)
            .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 14))
            .contentShape(RoundedRectangle(cornerRadius: 14))
            .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.4)
    }
}

extension ButtonStyle where Self == PrimaryButtonStyle {
    static var primary: PrimaryButtonStyle { PrimaryButtonStyle() }
}
