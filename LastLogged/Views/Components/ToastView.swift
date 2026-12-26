import SwiftUI

extension View {
    /// Shows the center's message over the bottom of this view.
    func toasts(_ center: ToastCenter?) -> some View { modifier(ToastHost(center: center)) }
}

private struct ToastHost: ViewModifier {
    let center: ToastCenter?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                if let center, let toast = center.current {
                    ToastView(toast: toast, center: center)
                        .id(toast.id)
                        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.easeOut(duration: 0.25), value: center?.current?.id)
            .sensoryFeedback(trigger: center?.current?.id) { _, id in
                guard id != nil else { return nil }
                switch center?.current?.kind {
                case .milestone: return .success
                case .failure: return .error
                default: return .impact(weight: .medium)
                }
            }
    }
}

private struct ToastView: View {
    let toast: ToastCenter.Toast
    let center: ToastCenter
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hasArrived = false

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) { content }
            VStack(alignment: .leading, spacing: 8) { content }
        }
        .padding(.leading, 16)
        .padding(.trailing, 6)
        .padding(.vertical, 6)
        .foregroundStyle(Color(.systemBackground))
        .background(Color(.label), in: RoundedRectangle(cornerRadius: 14))
        .frame(maxWidth: 520)
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("toast")
        .onAppear { hasArrived = true }
    }

    @ViewBuilder
    private var content: some View {
        HStack(spacing: 10) {
            icon.accessibilityHidden(true)
            Text(toast.message)
                .font(.subheadline.weight(.medium))
                .fixedSize(horizontal: false, vertical: true)
        }
        HStack(spacing: 0) {
            if toast.undo != nil {
                Button("Undo") { center.undo() }
                    .font(.subheadline.weight(.bold))
                    .padding(.horizontal, 12)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            Button { center.dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.footnote.weight(.bold))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Dismiss")
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var icon: some View {
        switch toast.kind {
        case .done: Image(systemName: "checkmark.circle.fill")
        case .failure: Image(systemName: "exclamationmark.triangle.fill")
        case .milestone:
            // The celebration: it draws itself in, or is simply there with Reduce Motion.
            Image(systemName: "party.popper.fill")
                .font(.title2)
                .rotationEffect(.degrees(reduceMotion || hasArrived ? 0 : -40))
                .scaleEffect(reduceMotion || hasArrived ? 1 : 0.2)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.5), value: hasArrived)
        }
    }
}

#Preview {
    let center = ToastCenter()
    return Color(.systemGroupedBackground)
        .toasts(center)
        .onAppear { center.show("Logged! That makes 7 times.", kind: .milestone) {} }
}
