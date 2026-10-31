import SwiftUI

// Blue circle in the lower-left corner of a card that opens the full-screen
// viewer. Same size and look as the share button on the Sent Card sheet.
struct CardExpandButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "arrow.up.left.and.arrow.down.right")
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(.white)
                .frame(width: 32, height: 32)
                .background(Color.brandBlue)
                .clipShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Open full screen")
    }
}
