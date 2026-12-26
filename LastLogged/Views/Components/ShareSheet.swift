import SwiftUI
import UIKit

/// The system share sheet, for a file made just before it opens. `ShareLink` needs its
/// item when the screen is drawn, and has no way to say that making it failed.
struct ShareSheet: UIViewControllerRepresentable {
    let urls: [URL]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: urls, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
