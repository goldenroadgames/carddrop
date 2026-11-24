import SwiftUI

extension Color {
    static let brandBlue = Color(red: 0, green: 122/255, blue: 1.0)  // #007AFF
    // CardDrop's standard yellow (#FFEC00) — used by the Caption color presets.
    // (Greetings' script yellow, greetingsScriptYellow, is a separate, warmer tone.)
    static let standardYellow = Color(red: 0xFF / 255.0, green: 0xEC / 255.0, blue: 0)
}

// MARK: - Swatch color picker
//
// Replaces the system ColorPicker (whose Grid / Spectrum / Sliders tabs can't be changed):
// a small round well that opens a compact grid of main colors, with "More colors" at the
// bottom for the system picker. Same use as ColorPicker("", selection:).labelsHidden().
struct SwatchColorPicker: View {
    @Binding var selection: Color
    var supportsOpacity: Bool = true

    @State private var showing = false

    private static func hex(_ rgb: UInt32) -> Color {
        Color(red: Double((rgb >> 16) & 0xFF) / 255, green: Double((rgb >> 8) & 0xFF) / 255, blue: Double(rgb & 0xFF) / 255)
    }

    // 3 rows of 6: neutrals and earth tones; red / blue families; warm and green colors.
    private static let swatches: [Color] = [
        hex(0xFFFFFF), hex(0xD2B48C), hex(0x8B5A2B), hex(0xC7C7CC), hex(0x6E6E73), hex(0x000000),
        hex(0xFF3B30), hex(0xA2161B), hex(0xFF2D55), hex(0x007AFF), hex(0x1C3F94), hex(0x30B0C7),
        hex(0xFAD140), hex(0xFF9500), hex(0x34C759), hex(0x1E7B34), hex(0xAF52DE), hex(0x5856D6),
    ]

    private static func components(_ c: Color) -> [CGFloat] {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(c).getRed(&r, green: &g, blue: &b, alpha: &a)
        return [r, g, b]
    }
    private func isSelected(_ c: Color) -> Bool {
        zip(Self.components(c), Self.components(selection)).allSatisfy { abs($0 - $1) < 0.02 }
    }

    var body: some View {
        Button { showing = true } label: {
            // A spectrum ring around the current color, like the system color well.
            ZStack {
                Circle().strokeBorder(
                    AngularGradient(colors: [.red, .yellow, .green, .cyan, .blue, .purple, .red], center: .center),
                    lineWidth: 4)
                Circle().fill(selection).padding(5)
                    .overlay(Circle().strokeBorder(Color.black.opacity(0.15), lineWidth: 0.5).padding(5))
            }
            .frame(width: 30, height: 30)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Color")
        .popover(isPresented: $showing) {
            VStack(spacing: 14) {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(34), spacing: 10), count: 6), spacing: 10) {
                    ForEach(0..<Self.swatches.count, id: \.self) { i in
                        let c = Self.swatches[i]
                        Button {
                            selection = c
                        } label: {
                            Circle().fill(c)
                                .overlay(Circle().strokeBorder(Color.black.opacity(0.2), lineWidth: 0.5))
                                .overlay(Circle().strokeBorder(Color.accentColor, lineWidth: 2.5).padding(-4)
                                    .opacity(isSelected(c) ? 1 : 0))
                                .frame(width: 34, height: 34)
                        }
                        .buttonStyle(.plain)
                    }
                }
                HStack {
                    // Apple's own color well (it opens Apple's full picker), with a plain label.
                    ColorPicker("", selection: $selection, supportsOpacity: supportsOpacity)
                        .labelsHidden()
                    Text("More colors")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(.brandBlue)
                    Spacer()
                    Button("Close") { showing = false }
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(.brandBlue)
                }
            }
            .padding(16)
            .frame(width: 6 * 34 + 5 * 10 + 32)
            .presentationCompactAdaptation(.popover)
        }
    }
}
