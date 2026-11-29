import SwiftUI
import Combine

/// One button of an `appDialog`. The first action is drawn as the blue main
/// pill; use `.secondary` for the grey pill (Cancel and the like).
struct AppDialogAction {
    enum Style { case main, secondary }
    let title: String
    let style: Style
    let action: () -> Void
    init(_ title: String, _ style: Style = .main, action: @escaping () -> Void = {}) {
        self.title = title
        self.style = style
        self.action = action
    }
}

/// The app's custom dialog (standard in CLAUDE.md): replaces a system `.alert`
/// or `.confirmationDialog` so the fonts follow the app, not the device's
/// Text Size setting. Attach it to a screen-sized view (not a small button),
/// because it is drawn as an overlay of the view it is attached to.
///
/// - Tapping a button closes the dialog first, then runs that button's action.
/// - `dismissOnBackdrop: true` is for plain notices: a tap anywhere closes it.
///   Leave it false for choices.
/// - An empty `title` shows only the message.
private struct AppDialogModifier: ViewModifier {
    let title: String
    let message: String?
    @Binding var isPresented: Bool
    let dismissOnBackdrop: Bool
    let actions: [AppDialogAction]

    private func pillLabel(_ item: AppDialogAction) -> some View {
        let isMain = item.style == .main
        let fill: Color = isMain ? Color.brandBlue : Color(.secondarySystemBackground)
        let text: Color = isMain ? Color.white : Color.primary
        return Text(item.title)
            .font(.system(size: 17, weight: .semibold))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(fill)
            .foregroundColor(text)
            .cornerRadius(999)
    }

    func body(content: Content) -> some View {
        content
            .overlay {
                if isPresented {
                    ZStack {
                        Color.black.opacity(0.35)
                            .ignoresSafeArea()
                            .contentShape(Rectangle())
                            .onTapGesture { if dismissOnBackdrop { isPresented = false } }
                        VStack(spacing: 12) {
                            if !title.isEmpty {
                                Text(title)
                                    .font(.system(size: 20, weight: .semibold))
                                    .foregroundColor(.primary)
                                    .multilineTextAlignment(.center)
                            }
                            if let message, !message.isEmpty {
                                Text(message)
                                    .font(.system(size: 17, weight: .medium))
                                    .foregroundColor(.primary)
                                    .multilineTextAlignment(.center)
                            }
                            ForEach(Array(actions.enumerated()), id: \.offset) { index, item in
                                Button {
                                    isPresented = false
                                    item.action()
                                } label: {
                                    pillLabel(item)
                                }
                                .buttonStyle(.plain)
                                .padding(.top, index == 0 ? 4 : 0)
                            }
                        }
                        .padding(24)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                        .padding(.horizontal, 48)
                    }
                    .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.2), value: isPresented)
    }
}

extension View {
    func appDialog(
        _ title: String,
        isPresented: Binding<Bool>,
        message: String? = nil,
        dismissOnBackdrop: Bool = false,
        actions: [AppDialogAction]
    ) -> some View {
        modifier(AppDialogModifier(
            title: title,
            message: message,
            isPresented: isPresented,
            dismissOnBackdrop: dismissOnBackdrop,
            actions: actions
        ))
    }
}
