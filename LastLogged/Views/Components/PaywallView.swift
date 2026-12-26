import SwiftUI

struct PaywallView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var model: PaywallModel

    init(model: PaywallModel = PaywallModel()) {
        _model = State(initialValue: model)
    }

    var body: some View {
        NavigationStack {
            Group {
                if let outcome = model.outcome {
                    outcomeView(outcome)
                } else {
                    plansView
                }
            }
            .navigationTitle("Premium")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if model.outcome == nil {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close") { dismiss() }
                    }
                }
            }
        }
        .task { await model.load() }
        .onAppear { AnalyticsService.shared.trackPaywallPresented() }
        // However it was closed: the button, a swipe, or after buying.
        .onDisappear {
            if model.outcome == nil { AnalyticsService.shared.trackPaywallDismissed() }
        }
    }

    // MARK: - Plans

    private var plansView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Last Logged Premium")
                        .font(.title.bold())
                        .accessibilityAddTraits(.isHeader)
                    Text("For when \(FreeTierLimits.maxTrackers) trackers aren't enough.")
                        .foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: 16) {
                    benefit("Unlimited trackers", free: "Free includes \(FreeTierLimits.maxTrackers).")
                    benefit(
                        "Your full history",
                        free: "Free shows the last \(FreeTierLimits.maxHistoryPerItem) entries for each tracker."
                    )
                    benefit("Every widget", free: "Free includes the small one, not medium, large or Lock Screen.")
                }

                switch model.state {
                case .loading:
                    ProgressView("Loading plans")
                        .frame(maxWidth: .infinity, minHeight: 160)
                case .failed(let reason):
                    VStack(spacing: 12) {
                        Text(reason)
                            .multilineTextAlignment(.center)
                        Button("Try Again") { Task { await model.load() } }
                            .buttonStyle(.bordered)
                    }
                    .frame(maxWidth: .infinity, minHeight: 160)
                case .ready(let offers):
                    VStack(spacing: 10) {
                        ForEach(offers) { planRow($0, saving: PlanOffer.annualSaving(in: offers)) }
                    }
                }

                // At the largest sizes the fine print would push the plans off screen.
                if textSize.isAccessibilitySize {
                    terms.frame(maxWidth: .infinity)
                    footerLinks.frame(maxWidth: .infinity)
                }
            }
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
            .padding(24)
        }
        .safeAreaInset(edge: .bottom) { purchaseBar }
    }

    private func benefit(_ title: LocalizedStringKey, free: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: "checkmark")
                .fontWeight(.semibold)
                .foregroundStyle(Color.accentColor)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(free)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func planRow(_ offer: PlanOffer, saving: Int?) -> some View {
        let isSelected = model.selected == offer.plan
        return Button {
            model.selected = offer.plan
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Image(systemName: isSelected ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                VStack(alignment: .leading, spacing: 2) {
                    // On one line, so that every plan fits above the button.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) {
                            name(of: offer, saving: saving)
                            Spacer(minLength: 8)
                            Text(offer.priceLine)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            name(of: offer, saving: saving)
                            Text(offer.priceLine)
                        }
                    }
                    if let intro = offer.introLine {
                        Text(intro)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(isSelected ? Color.accentColor : .secondary.opacity(0.4), lineWidth: isSelected ? 2 : 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(model.isBusy)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private func name(of offer: PlanOffer, saving: Int?) -> some View {
        Text(offer.title).font(.headline)
        if offer.plan == .annual, let saving {
            Text("Save \(saving)%")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.accentColor)
        }
    }

    // MARK: - Buying

    private var purchaseBar: some View {
        VStack(spacing: 8) {
            if let message = model.message {
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(UrgencyLevel.overdue.color)
                    .multilineTextAlignment(.center)
                    .onAppear { UIAccessibility.post(notification: .announcement, argument: message) }
            }

            if let offer = model.selectedOffer {
                if textSize.isAccessibilitySize {
                    // The price stays next to the button whatever the text size.
                    Text(offer.priceLine).font(.footnote)
                } else {
                    terms
                }

                Button {
                    Task { await model.buy() }
                } label: {
                    Group {
                        if model.isBusy {
                            ProgressView()
                        } else {
                            Text(offer.buttonTitle).fontWeight(.semibold)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                }
                .buttonStyle(.primary)
                .disabled(model.isBusy)
                .accessibilityLabel(offer.buttonTitle)
            }

            if !textSize.isAccessibilitySize { footerLinks }
        }
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
        .background(.background)
    }

    @ViewBuilder
    private var terms: some View {
        if let offer = model.selectedOffer {
            Text(offer.terms)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var footerLinks: some View {
        ViewThatFits {
            HStack(spacing: 20) { links }
            VStack(spacing: 0) { links }
        }
        .font(.footnote)
    }

    @ViewBuilder
    private var links: some View {
        Button("Restore Purchases") { Task { await model.restore() } }
            .disabled(model.isBusy)
            .frame(minHeight: 44)
        Link("Terms", destination: AppLinks.terms).frame(minHeight: 44)
        Link("Privacy", destination: AppLinks.privacy).frame(minHeight: 44)
    }

    // MARK: - Afterwards

    private func outcomeView(_ outcome: PaywallModel.Outcome) -> some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: outcome == .pending ? "hourglass" : "checkmark.circle.fill")
                .font(.system(size: 56))
                .foregroundStyle(Color.accentColor)
                .accessibilityHidden(true)
            Group {
                switch outcome {
                case .purchased: Text("You're on Premium. Thank you!")
                case .restored: Text("Your Premium purchase is restored.")
                case .pending: Text("Waiting for approval")
                }
            }
            .font(.title2.bold())
            .multilineTextAlignment(.center)
            if outcome == .pending {
                Text("The App Store hasn't confirmed this payment yet. Premium turns on by itself as soon as it does.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            Spacer()
            Button { dismiss() } label: {
                Text("Done")
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
            }
            .buttonStyle(.primary)
        }
        .frame(maxWidth: 560)
        .padding(24)
    }
}

#Preview {
    PaywallView()
}
