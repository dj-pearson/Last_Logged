import SwiftUI

struct ContentView: View {
    @AppStorage("onboardingCompleted") private var onboardingCompleted = false

    var body: some View {
        Group {
            if onboardingCompleted {
                HomeView()
            } else {
                OnboardingView()
            }
        }
        .onOpenURL { url in
            // Universal Links and the widget's lastlogged:// scheme both land
            // here. Unrecognised URLs are dropped by the router.
            DeepLinkRouter.shared.handle(url)
        }
    }
}

#Preview {
    ContentView()
}
