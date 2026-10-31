import SwiftUI
import SafariServices

// In-app browser (real Safari rendering, Apple's own Done button) so the sender
// can view a card's web page without leaving the app.
struct SafariView: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> SFSafariViewController {
        SFSafariViewController(url: url)
    }

    func updateUIViewController(_ uiViewController: SFSafariViewController, context: Context) {}
}
