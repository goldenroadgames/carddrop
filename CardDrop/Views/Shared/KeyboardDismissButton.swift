import SwiftUI
import Combine
import UIKit

// A blue "hide keyboard" button that floats at the top-right of the keyboard
// whenever it is up, on every step that uses `.keyboardDismissButton()`.
// Looks like the old Write Card toolbar item (same icon, size and blue circle),
// but it is driven by the keyboard notifications rather than SwiftUI's
// `.keyboard` toolbar placement, which only shows when the focused field's
// toolbar chain picks it up (so it came and went). It hides the keyboard only:
// panels and dialogs stay open, so fonts and colors can be chosen next.
//
// Attach it as the LAST modifier of a step that also ignores the keyboard safe
// area (`.ignoresSafeArea(.keyboard, edges: .bottom)`), so the button's bottom
// edge is the screen's bottom edge, minus only the home-indicator inset.
private struct KeyboardDismissOverlay: ViewModifier {
    @State private var keyboardHeight: CGFloat = 0
    // Home-indicator inset below this view; the keyboard's own frame already
    // includes that strip, so it is taken off to land just above the keyboard.
    @State private var bottomInset: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.bottom } action: { bottomInset = $0 }
            .overlay(alignment: .bottomTrailing) {
                if keyboardHeight > 0 {
                    Button {
                        UIApplication.shared.sendAction(
                            #selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    } label: {
                        Image(systemName: "keyboard.chevron.compact.down")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(.white)
                            .frame(width: 38, height: 38)
                            .background(Color.brandBlue)
                            .clipShape(Circle())
                    }
                    .accessibilityLabel("Hide keyboard")
                    .padding(.trailing, 12)
                    .padding(.bottom, max(0, keyboardHeight - bottomInset) + 6)
                    .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.2), value: keyboardHeight > 0)
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { note in
                guard let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
                keyboardHeight = max(0, UIScreen.main.bounds.height - frame.minY)
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                keyboardHeight = 0
            }
    }
}

extension View {
    func keyboardDismissButton() -> some View {
        modifier(KeyboardDismissOverlay())
    }
}
