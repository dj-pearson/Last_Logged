import SwiftUI
import SwiftData

struct OnboardingView: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.modelContext) private var modelContext
    @State private var viewModel: OnboardingViewModel?
    @State private var showingAuth = false

    init(viewModel: OnboardingViewModel? = nil) {
        _viewModel = State(initialValue: viewModel)
    }

    var body: some View {
        Group {
            if let viewModel {
                pages(viewModel: viewModel)
            } else {
                ProgressView()
            }
        }
        .onAppear {
            if viewModel == nil {
                viewModel = OnboardingViewModel(modelContext: modelContext)
            }
        }
    }

    private func pages(viewModel: OnboardingViewModel) -> some View {
        TabView(selection: Bindable(viewModel).currentPage) {
            welcomePage(viewModel: viewModel).tag(0)
            startersPage(viewModel: viewModel).tag(1)
            widgetPage(viewModel: viewModel).tag(2)
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .sheet(isPresented: $showingAuth) {
            viewModel.continueWithExistingAccount()
        } content: {
            AuthView()
        }
        .alert("Your trackers weren't saved", isPresented: Bindable(viewModel).hasFailedToSave) {
            Button("Try Again") { viewModel.completeOnboarding() }
            Button("Continue Without Them", role: .cancel) { viewModel.skipStarters() }
        } message: {
            Text("error.saveFailed")
        }
    }

    private static let pageCount = 3

    /// Pages slide in, unless Reduce Motion is on.
    private func show(page: Int, viewModel: OnboardingViewModel) {
        withAnimation(reduceMotion ? nil : .default) { viewModel.currentPage = page }
    }

    /// Content that scrolls at large text sizes, over buttons that stay in reach.
    private func page<Content: View, Buttons: View>(
        _ number: Int, @ViewBuilder content: () -> Content, @ViewBuilder buttons: () -> Buttons
    ) -> some View {
        ScrollView {
            content()
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 24)
                .padding(.vertical, 32)
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 4) {
                OnboardingProgress(page: number, of: Self.pageCount)
                    .padding(.bottom, 4)
                buttons()
            }
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 24)
                .padding(.vertical, 8)
                .background(.background)
        }
    }

    private func primaryButton(_ title: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .fontWeight(.semibold)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
        }
        .buttonStyle(.primary)
    }

    // MARK: - Welcome

    private func welcomePage(viewModel: OnboardingViewModel) -> some View {
        page(0) {
            VStack(spacing: 32) {
                Image(systemName: "clock.badge.checkmark.fill")
                    .font(.system(size: 72))
                    .foregroundStyle(Color.accentColor)
                    .accessibilityHidden(true)
                    .padding(.top, 40)

                VStack(spacing: 12) {
                    Text("When did I last do that?")
                        .font(.largeTitle.bold())
                        .multilineTextAlignment(.center)
                        .accessibilityAddTraits(.isHeader)

                    Text("Last Logged keeps the date of the last oil change, dentist visit or call home, and tells you when it's time again.")
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }

                VStack(alignment: .leading, spacing: 16) {
                    valueRow(icon: "hand.tap.fill", text: "Log it with one tap")
                    valueRow(icon: "clock.fill", text: "See how long it's been")
                    valueRow(icon: "bell.fill", text: "Get a reminder on the day it's due")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } buttons: {
            primaryButton("Get Started") { show(page: 1, viewModel: viewModel) }
            Button("I already have an account") { showingAuth = true }
                .frame(minHeight: 44)
                .accessibilityHint("Sign in to bring back your trackers")
        }
    }

    private func valueRow(icon: String, text: LocalizedStringKey) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(Color.accentColor)
                .frame(width: 32)
                .accessibilityHidden(true)
            Text(text)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: - Starters

    private func startersPage(viewModel: OnboardingViewModel) -> some View {
        page(1) {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("What do you want to track?")
                        .font(.title.bold())
                        .accessibilityAddTraits(.isHeader)
                    if let limit = viewModel.limit {
                        Text("Pick up to \(limit) to start with. That's what the free plan holds.")
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Pick any you like. You can change them later.")
                            .foregroundStyle(.secondary)
                    }
                }

                ForEach(viewModel.groups) { group in
                    VStack(alignment: .leading, spacing: 4) {
                        CategoryHeader(category: group.category)
                        ForEach(group.starters) { starter in
                            starterRow(starter, viewModel: viewModel)
                        }
                    }
                }
            }
        } buttons: {
            if let limit = viewModel.limit {
                Text("\(viewModel.selectedIds.count) of \(limit) picked")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            primaryButton(viewModel.selectedIds.isEmpty ? "Skip for Now" : "Continue") {
                show(page: 2, viewModel: viewModel)
            }
        }
    }

    private func starterRow(_ starter: TemplateItem, viewModel: OnboardingViewModel) -> some View {
        let isSelected = viewModel.isSelected(starter)
        return Button {
            viewModel.toggle(starter)
        } label: {
            HStack(spacing: 14) {
                if !typeSize.isAccessibilitySize {
                    Image(systemName: SymbolName.drawable(starter.iconName))
                        .foregroundStyle(.secondary)
                        .frame(width: 32)
                        .accessibilityHidden(true)
                }
                Text(starter.name)
                Spacer()
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!viewModel.canToggle(starter))
        .accessibilityLabel(starter.name)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: - Widget

    private func widgetPage(viewModel: OnboardingViewModel) -> some View {
        page(2) {
            VStack(spacing: 32) {
                Image(systemName: "square.grid.2x2.fill")
                    .font(.system(size: 64))
                    .foregroundStyle(Color.accentColor)
                    .accessibilityHidden(true)
                    .padding(.top, 40)

                VStack(spacing: 12) {
                    Text("Keep it on your Home Screen")
                        .font(.title.bold())
                        .multilineTextAlignment(.center)
                        .accessibilityAddTraits(.isHeader)

                    Text("The widget shows what's due next without opening the app.")
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }

                WidgetSteps()
            }
        } buttons: {
            primaryButton("Start Using Last Logged") { viewModel.completeOnboarding() }
        }
    }
}

/// Which page of the three this is. The pages can't be told apart by sight alone.
private struct OnboardingProgress: View {
    let page: Int
    let count: Int

    init(page: Int, of count: Int) {
        self.page = page
        self.count = count
    }

    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<count, id: \.self) { index in
                Capsule()
                    .fill(index == page ? Color.accentColor : Color(.tertiaryLabel))
                    .frame(width: index == page ? 20 : 8, height: 8)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Step \(page + 1) of \(count)"))
    }
}

#Preview {
    OnboardingView()
        .modelContainer(for: [TrackerItem.self, CompletionLog.self, TrackerCategory.self], inMemory: true)
}
