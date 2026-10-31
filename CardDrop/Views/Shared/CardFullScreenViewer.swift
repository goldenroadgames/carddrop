import SwiftUI

// The app is portrait-only; the full-screen card viewer is the one place the
// phone may rotate. AppDelegate returns `mask` from
// supportedInterfaceOrientationsFor.
enum AppOrientation {
    nonisolated(unsafe) static var mask: UIInterfaceOrientationMask = .portrait

    static func allowRotation(_ allow: Bool) {
        mask = allow ? .allButUpsideDown : .portrait
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive }) else { return }
        var top = scene.keyWindow?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        top?.setNeedsUpdateOfSupportedInterfaceOrientations()
        // Closing while the phone is on its side: turn the app back upright.
        if !allow {
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait)) { _ in }
        }
    }
}

// One side of a card in the full-screen viewer.
struct CardViewerFace {
    let image: UIImage?
    let label: String?
}

// Opens from the expand button on a card (Sent Card sheet, Preview step).
// Tap the card to flip through `faces`; Close at the top left; the phone may
// rotate while this is open.
struct CardFullScreenViewer: View {
    let faces: [CardViewerFace]

    @Environment(\.dismiss) private var dismiss
    @State private var index: Int
    @State private var scaleX: CGFloat = 1.0

    init(faces: [CardViewerFace], startIndex: Int) {
        self.faces = faces
        _index = State(initialValue: faces.indices.contains(startIndex) ? startIndex : 0)
    }

    var body: some View {
        ZStack {
            Color(uiColor: .systemBackground).ignoresSafeArea()

            VStack(spacing: 0) {
                topBar
                GeometryReader { geo in
                    Group {
                        if let img = faces[index].image {
                            Image(uiImage: img)
                                .resizable()
                                .scaledToFit()
                                .compositingGroup()
                                .shadow(color: .black.opacity(0.25), radius: 10, x: 0, y: 5)
                                .scaleEffect(x: scaleX, y: 1)
                                .onTapGesture { flip() }
                        } else {
                            ProgressView()
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.vertical, 12)
                    .frame(width: geo.size.width, height: geo.size.height)
                }
            }
        }
        .onAppear { AppOrientation.allowRotation(true) }
        .onDisappear { AppOrientation.allowRotation(false) }
    }

    // Close sits top left (same look as the Close on the Inspire deck); the
    // label is centred and the right side is left empty.
    private var topBar: some View {
        ZStack {
            if let label = faces[index].label {
                Text(label)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundColor(.brandBlue)
            }
            HStack {
                Button(action: { dismiss() }) {
                    Text("Close")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundColor(.brandBlue)
                }
                Spacer()
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
    }

    private func flip() {
        guard faces.count > 1 else { return }
        withAnimation(.easeIn(duration: 0.18)) { scaleX = 0 }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
            index = (index + 1) % faces.count
            withAnimation(.easeOut(duration: 0.18)) { scaleX = 1 }
        }
    }
}
