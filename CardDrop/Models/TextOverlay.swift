import SwiftUI
import UIKit

// MARK: - QR Overlay (secret message on front)

struct QROverlay: Identifiable {
    var id: UUID = UUID()
    /// The raw text the user typed. Empty = no user input yet.
    var userInputText: String = ""
    /// The actual text encoded in the QR. Defaults to the promo tagline until the user types something.
    var content: String = QROverlay.defaultContent
    var normalizedPosition: CGPoint = CGPoint(x: 0.25, y: 0.75)

    /// Fixed print size: 225 px (0.75in at 300 dpi) on both the 4x6 and the 6x9. As a share of the
    /// 6x9-shaped front canvas (1875 px on its short side, which the editor mirrors) that is 225/1875.
    /// The 4x6 print canvas is smaller (1275 px), so its export passes 225/1275 instead
    /// (see PostcardFrontCanvas.qrSizeFraction).
    static let fixedNormalizedSize: CGFloat = 225.0 / 1875.0

    static let defaultContent = "CardDrop - the OG Personal Messenger"

    // The front print canvas is always baked at a fixed 300 DPI (see
    // CardRenderer.frontLongSideBleed / frontShortSideBleed), so 1/2" from the
    // bleed edge (1/4" inside the safe zone) is a constant number of print-canvas points regardless of card size —
    // converting through printCanvasSize/canvasSize's ratio lands it in
    // whatever canvasSize's own point space is (editor or print), same
    // approach as TextOverlayItemView's safeInset.
    // With a Classic border the inset is the shared safe-zone share of the photo (PostcardDraft.classicSafeZoneFraction)'s width instead (the border already
    // clears the card edge).
    private static func insetPoints(canvasSize: CGSize, printCanvasSize: CGSize, classicBorder: Bool = false) -> CGFloat {
        if classicBorder { return PostcardDraft.classicSafeZoneFraction * canvasSize.width }
        guard printCanvasSize.width > 0 else { return 8 }
        return (0.5 * 300) * (canvasSize.width / printCanvasSize.width)
    }

    /// Snaps normalizedPosition to the nearest corner given the canvas size, inset 1/4" from each edge.
    mutating func snapToNearestCorner(canvasSize: CGSize, printCanvasSize: CGSize, classicBorder: Bool = false) {
        let size = QROverlay.fixedNormalizedSize * min(canvasSize.width, canvasSize.height)
        let pad = Self.insetPoints(canvasSize: canvasSize, printCanvasSize: printCanvasSize, classicBorder: classicBorder)
        let halfSize = size / 2
        let margin = (halfSize + pad) / canvasSize.width
        let marginV = (halfSize + pad) / canvasSize.height

        let corners: [CGPoint] = [
            CGPoint(x: margin,       y: marginV),
            CGPoint(x: 1 - margin,   y: marginV),
            CGPoint(x: margin,       y: 1 - marginV),
            CGPoint(x: 1 - margin,   y: 1 - marginV),
        ]
        let nearest = corners.min(by: {
            hypot($0.x - normalizedPosition.x, $0.y - normalizedPosition.y) <
            hypot($1.x - normalizedPosition.x, $1.y - normalizedPosition.y)
        }) ?? corners[3]
        normalizedPosition = nearest
    }

    /// Flips horizontal between left and right corners, preserving top/bottom.
    mutating func flipHorizontal(canvasSize: CGSize, printCanvasSize: CGSize, classicBorder: Bool = false) {
        let size = QROverlay.fixedNormalizedSize * min(canvasSize.width, canvasSize.height)
        let pad = Self.insetPoints(canvasSize: canvasSize, printCanvasSize: printCanvasSize, classicBorder: classicBorder)
        let margin = (size / 2 + pad) / canvasSize.width
        normalizedPosition.x = normalizedPosition.x < 0.5 ? 1 - margin : margin
    }

    /// Flips vertical between top and bottom corners, preserving left/right.
    mutating func flipVertical(canvasSize: CGSize, printCanvasSize: CGSize, classicBorder: Bool = false) {
        let size = QROverlay.fixedNormalizedSize * min(canvasSize.width, canvasSize.height)
        let pad = Self.insetPoints(canvasSize: canvasSize, printCanvasSize: printCanvasSize, classicBorder: classicBorder)
        let marginV = (size / 2 + pad) / canvasSize.height
        normalizedPosition.y = normalizedPosition.y < 0.5 ? 1 - marginV : marginV
    }
}

// MARK: - Background Style

enum TextBgStyle: String, CaseIterable {
    case none    = "None"
    case box     = "Box"
    case speech  = "Speech"
    case thought = "Thought"
    case rectangle = "Rectangle"

    var systemImage: String {
        switch self {
        case .none:      return "square.slash"
        case .box:       return "capsule.fill"
        case .speech:    return "message.fill"
        case .thought:   return "cloud.fill"
        case .rectangle: return "rectangle.fill"
        }
    }

    // Order the style buttons appear in, in both the Caption sheet and the
    // edit panel.
    static let displayOrder: [TextBgStyle] = [.speech, .thought, .rectangle, .box, .none]

    // User-facing names for the Caption sheet (rawValues are persisted, so
    // .box stays "Box" underneath while showing as "Pill").
    var displayName: String {
        switch self {
        case .none:      return "Float"
        case .box:       return "Pill"
        case .speech:    return "Speech"
        case .thought:   return "Thought"
        case .rectangle: return "Rectangle"
        }
    }
}

// MARK: - Tail horizontal position

// Two stops (left / right) that the H tail-position button in the edit
// panel cycles through in an endless loop on each tap. Each is positioned
// 25% of the bubble's CURRENT width in from its respective edge (see
// SpeechBubbleShape/ThoughtBubbleShape) — proportional to width rather than
// a fixed pixel offset, so the tail stays correctly attached as the bubble
// is resized wider via the Width slider.
enum TailHPosition: Int, CaseIterable {
    case left, right

    var next: TailHPosition {
        TailHPosition(rawValue: (rawValue + 1) % TailHPosition.allCases.count) ?? .left
    }
}

// MARK: - Model

struct TextOverlay: Identifiable {
    let id: UUID
    var text: String
    var normalizedPosition: CGPoint   // 0–1 relative to canvas width/height
    var normalizedWidth: CGFloat      // 0–1 relative to canvas width
    var fontName: String
    var fontSize: CGFloat             // absolute pt size at the time of creation (at canvasWidth)
    var canvasWidth: CGFloat          // canvas width when fontSize was set; used for proportional scaling
    var textColor: Color
    var bgStyle: TextBgStyle
    var bgColor: Color
    var tailHPosition: TailHPosition = .left  // left/right — cycled by the edit panel button
    var tailFlippedV: Bool            // mirror tail top↔bottom (speech only)
    // Whether the Box/Speech/Thought background shape draws its outline —
    // on by default (matches the look every existing overlay already has).
    var borderEnabled: Bool = true
    // Border color when enabled: black (default, the look every existing
    // overlay has) or the text's own color. The edit panel's Border pill
    // cycles Off → Black → Font color.
    var borderUsesFontColor: Bool = false
    var borderColor: Color { borderUsesFontColor ? textColor : .black }
    // True while the width is still the automatic fit-to-text size — editing
    // the text re-fits it. The Width slider clears this, so a width the user
    // set by hand is left alone.
    var widthAutoFit: Bool = false
    // True once the user has moved the Width slider (never set by code). A caption
    // not set by hand grows toward the max width as letters are added, then wraps.
    var widthSetByHand: Bool = false
    // Halo behind the text glyphs — on by default, but only drawn (and only
    // offered in the edit panel) when the style is Float (.none); with a
    // container it adds nothing. Its color isn't chosen: see haloColor.
    var haloEnabled: Bool = true

    // Which color the halo uses while it's on: picked automatically from the
    // text color (.auto, the default), or fixed black / white.
    enum HaloChoice: String { case auto, black, white }
    var haloChoice: HaloChoice = .auto

    // The Halo button is a roundabout of three: black -> white -> off -> black.
    // A new caption starts on .auto (black, or white behind
    // very dark text), which behaves as whichever of black / white it resolves to.
    mutating func cycleHalo() {
        if !haloEnabled {
            haloEnabled = true
            haloChoice = .black
            return
        }
        if haloIsWhite {
            haloEnabled = false           // white -> off
            haloChoice = .auto
        } else {
            haloChoice = .white           // black -> white
        }
    }

    // Whether the halo being drawn (when on) is white.
    var haloIsWhite: Bool {
        switch haloChoice {
        case .black: return false
        case .white: return true
        case .auto:
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            UIColor(textColor).getRed(&r, green: &g, blue: &b, alpha: &a)
            return 0.299 * r + 0.587 * g + 0.114 * b < Self.haloWhiteBelowLuma
        }
    }

    // Auto: black for most text colors, white when the text is very dark
    // (Rec. 601 luma below this cutoff) — tune here.
    private static let haloWhiteBelowLuma: CGFloat = 0.2
    var haloColor: Color { haloIsWhite ? .white : .black }

    static let availableFonts: [(name: String, displayName: String)] = [
        // Fonts bundled in the app are registered at launch. Mostly single-weight,
        // so Bold / Italic have little or no effect on them (see resolvedFontName).
        // The first entry is the default for new captions.
        ("ComicNeue-Bold",       "Comic Neue"),
        ("AmericanTypewriter",   "Typewriter"),
        ("HelveticaNeue",        "Helvetica"),
        ("DancingScript-Regular", "Dancing"),
        ("Georgia",              "Georgia"),
        ("Caveat-SemiBold",      "Caveat"),
        ("SpecialElite-Regular", "Elite"),
        // The bold ones
        ("BowlbyOneSC-Regular",  "Bowlby"),
        ("Caprasimo-Regular",    "Caprasimo"),
        ("LibreFranklin-Black",  "Franklin"),
    ]

    var rotation: Double = 0            // degrees
    // Text arc, containerless captions only: -100...100, 0 = straight,
    // positive bows up, negative curves down (see ArcTextView.swift).
    var arc: Double = 0
    /// Letter spacing (tracking), every caption style: 0...30 in font-size units, 0 = normal.
    var spacing: Double = 0
    var effectiveSpacing: CGFloat { CGFloat(spacing) }
    var isBold:   Bool   = false
    var isItalic: Bool   = false
    /// Justification of a containerless straight caption (left / center / right). Captions with a
    /// container, and arced captions, stay centered.
    var alignment: CaptionAlignment = .center

    /// Returns the PostScript font name that matches the requested bold/italic traits.
    static func resolvedFontName(base: String, bold: Bool, italic: Bool) -> String {
        switch base {
        case "Georgia":
            if bold && italic { return "Georgia-BoldItalic" }
            if bold           { return "Georgia-Bold" }
            if italic         { return "Georgia-Italic" }
        case "HelveticaNeue":
            if bold && italic { return "HelveticaNeue-BoldItalic" }
            if bold           { return "HelveticaNeue-Bold" }
            if italic         { return "HelveticaNeue-Italic" }
        case "AmericanTypewriter":
            if bold           { return "AmericanTypewriter-Bold" }
        case "Futura-Medium":
            if bold && italic { return "Futura-BoldOblique" }
            if bold           { return "Futura-Bold" }
            if italic         { return "Futura-MediumItalic" }
        case "LobsterTwo":
            if bold && italic { return "LobsterTwo-BoldItalic" }
            if bold           { return "LobsterTwo-Bold" }
            if italic         { return "LobsterTwo-Italic" }
        case "DancingScript-Regular":
            if bold           { return "DancingScript-Bold" }
        case "Caveat-SemiBold", "SpecialElite-Regular", "BowlbyOneSC-Regular", "Bangers-Regular",
             "Caprasimo-Regular", "LibreFranklin-Black", "BalooBhaijaan2-ExtraBold", "ComicNeue-Bold":
            break   // single weight: nothing to switch to
        default:
            return TextOverlay.resolvedFontName(base: "HelveticaNeue", bold: bold, italic: italic)
        }
        return base
    }

    var resolvedFontName: String {
        TextOverlay.resolvedFontName(base: fontName, bold: isBold, italic: isItalic)
    }

    // Extra breathing room the oval speech bubble and cloud need on top of
    // their fixed padding, as a fraction of the text block's width (H) and
    // height (V) per side. A rectangle of text only fits inside an oval if its
    // corners do, so the padding has to grow with the text block — a fixed pad
    // lets the ends of a wrapped last line poke outside the outline. One place
    // to tune; the thought cloud needs much less than the speech oval.
    static func bubbleExtraFactors(for style: TextBgStyle) -> (h: CGFloat, v: CGFloat) {
        switch style {
        case .speech:  return (0.05, 0.20)
        case .thought: return (0.03, 0.05)
        default:       return (0, 0)
        }
    }

    /// Default distance between lines (hard returns and wrapped lines) as a share of the font
    /// size, the same for every font. Fonts' built-in line heights run 1.0-1.5 em and look too
    /// loose. Each caption stores its own value (the Lines slider), range `lineSpacingRange`.
    static let defaultLineSpacing: Double = 0.85
    static let lineSpacingRange: ClosedRange<Double> = 0.6...1.4
    /// Line spacing of this caption: lines are this share of the font size apart.
    var lineSpacing: Double = TextOverlay.defaultLineSpacing

    /// Line-to-line distance for `font` at this caption's line spacing.
    func linePitch(for font: UIFont) -> CGFloat {
        font.pointSize * CGFloat(lineSpacing)
    }

    /// Extra spacing between lines (negative = tighter than the font's own) that brings SwiftUI
    /// Text and the height measurements to that same pitch.
    func lineSpacingDelta(for font: UIFont) -> CGFloat {
        linePitch(for: font) - font.lineHeight
    }

    /// `rawHeight` (a boundingRect height at the font's own line height) adjusted to this pitch.
    func tightenedHeight(_ rawHeight: CGFloat, font: UIFont) -> CGFloat {
        let lines = max(1, (rawHeight / font.lineHeight).rounded())
        return rawHeight + (lines - 1) * lineSpacingDelta(for: font)
    }

    // Wrapped text height at boxWidth (already-scaled units).
    func measuredTextHeight(boxWidth: CGFloat, scale: CGFloat) -> CGFloat {
        let size = min(fontSize, 120) * scale
        let font = UIFont(name: resolvedFontName, size: size) ?? UIFont.systemFont(ofSize: size)
        // Containers lay their text out with arcLayout, so measure the very same layout.
        if bgStyle != .none, let layout = arcLayout(boxWidth: boxWidth, scale: scale, haloMargin: 0, inContainer: true) {
            return ceil(layout.size.height)
        }
        let bounding = ((text.isEmpty ? " " : text) as NSString).boundingRect(
            with: CGSize(width: boxWidth, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font, .kern: effectiveSpacing * scale],
            context: nil
        )
        return ceil(tightenedHeight(bounding.height, font: font))
    }

    // The extra padding above, in the same (already scaled) units as
    // boxWidth. Text height is measured, matching how containerSize does it.
    func bubbleExtraPadding(boxWidth: CGFloat, scale: CGFloat) -> CGSize {
        let k = Self.bubbleExtraFactors(for: bgStyle)
        if bgStyle == .box {
            // Pill: the round ends cut into the corners of a multi-line block, so the taller the
            // text, the more side room it needs (the circle's inset at the text's corner).
            let h = measuredTextHeight(boxWidth: boxWidth, scale: scale)
            let r = (h + 24 * scale) / 2
            let inset = r - sqrt(max(0, r * r - (h / 2) * (h / 2)))
            return CGSize(width: max(0, inset + 10 * scale - 24 * scale), height: 0)
        }
        guard k.h > 0 || k.v > 0 else { return .zero }
        let textHeight = measuredTextHeight(boxWidth: boxWidth, scale: scale)
        var extraW = k.h * boxWidth
        if bgStyle == .thought, textHeight > 0 {
            // The cloud's outline dips at the top and bottom (two overlapping ellipses), and the
            // cloud is scaled by the bubble's WIDTH, so only extra width keeps the text block
            // inside it. Widen until the whole block (top, bottom and sides) fits with clearance.
            let need = Self.thoughtBubbleWidthNeeded(textWidth: boxWidth, textHeight: textHeight,
                                                     clearance: Self.thoughtClearanceEm * min(fontSize, 120) * scale)
            extraW = max(extraW, (need - boxWidth) / 2 - 4 * scale)   // 4 = the fixed side pad (2 + cloud 2) per side
        }
        return CGSize(width: extraW, height: k.v * textHeight)
    }

    /// Empty space kept between the text block and the cloud outline on every side, in em
    /// (a share of the font size), so letters never crowd the dips at the top and bottom.
    static let thoughtClearanceEm: CGFloat = 0.18

    // Widest centered text block (in the cloud's 605x380 design units) that fits inside the
    // cloud's outline, by the block's width/height ratio. Measured by fitting a rectangle inside
    // the two traced ellipses (including the cloud's -8 degree tilt).
    private static let thoughtFitTable: [(aspect: CGFloat, width: CGFloat)] = [
        (0.4, 118.5), (0.6, 166.3), (0.8, 205.7), (1, 246.8), (1.25, 308.2), (1.6, 386.6), (2, 438.7), (2.5, 473.9), (3, 496.8), (4, 523.5), (5, 537.5), (6, 545.8), (8, 554.5), (10, 558.8),
    ]

    /// Bubble width at which a `textWidth` x `textHeight` block, plus `clearance` on every side,
    /// fits inside the thought cloud.
    static func thoughtBubbleWidthNeeded(textWidth: CGFloat, textHeight: CGFloat, clearance: CGFloat) -> CGFloat {
        let tw = textWidth, th = textHeight + 2 * clearance
        let a = min(max(tw / th, thoughtFitTable[0].aspect), thoughtFitTable[thoughtFitTable.count - 1].aspect)
        var fit = thoughtFitTable[thoughtFitTable.count - 1].width
        for i in 1..<thoughtFitTable.count where a <= thoughtFitTable[i].aspect {
            let lo = thoughtFitTable[i - 1], hi = thoughtFitTable[i]
            fit = lo.width + (hi.width - lo.width) * (a - lo.aspect) / (hi.aspect - lo.aspect)
            break
        }
        return tw * cloudDesignWidth / fit
    }
    private static let cloudDesignWidth: CGFloat = 605

    // Space reserved on the tail side. The traced speech-bubble art stretches
    // over the WHOLE rect, and its tail is ~19% of the art's height (the oval
    // body is the other ~81%). A fixed-size reserve therefore left the oval
    // smaller than the padding assumed — and, because the body sits high in
    // the art, the text sat below the oval's center. Reserving the tail as a
    // fixed fraction of the oval-body height makes the oval exactly text +
    // padding, with the text vertically centered in it.
    func tailReserve(boxWidth: CGFloat, scale: CGFloat) -> CGFloat {
        switch bgStyle {
        case .speech:
            let extra = bubbleExtraPadding(boxWidth: boxWidth, scale: scale)
            let ovalHeight = measuredTextHeight(boxWidth: boxWidth, scale: scale)
                + 2 * (12 * scale + extra.height)
            return SpeechBubbleShape.tailToBodyRatio * ovalHeight
        case .thought:
            return ThoughtBubbleShape.tailHeight(scale: scale)
        default:
            return 0
        }
    }

    // Sets normalizedWidth so the text column just fits the current text on one
    // line, capped so the whole bubble is at most 0.66 of the canvas width
    // (longer text then wraps). Only sizes the starting width — the Width
    // slider's own range is unchanged. Measured in editor points at
    // canvasWidth, matching how normalizedWidth is later scaled. No-op for
    // blank text or legacy overlays with no canvasWidth.
    // Extra room, as a fraction of the font size, added to a measured line so
    // slanted / display fonts (Bangers, Bowlby...) whose last letter reaches
    // past its advance width aren't clipped at the right edge.
    private static let fitOverhangFraction: CGFloat = 0.25

    // Growing the font (or switching font / bold / italic) on a caption the
    // user has sized by hand: with no hard line breaks, widen it just enough
    // to keep the text on one line, up to the same max as autoFitWidth().
    // Only ever widens, so a width set by hand is never narrowed.
    mutating func widenToFit() {
        guard !text.contains(where: \.isNewline) else { return }
        let before = normalizedWidth
        autoFitWidth()
        if normalizedWidth < before { normalizedWidth = before }
    }

    mutating func autoFitWidth() {
        guard !text.isEmpty, canvasWidth > 0 else { return }
        let size = min(fontSize, 120)
        let font = UIFont(name: resolvedFontName, size: size) ?? UIFont.systemFont(ofSize: size)
        let widest = text.components(separatedBy: .newlines)
            .map { ($0 as NSString).size(withAttributes: [.font: font, .kern: effectiveSpacing]).width }
            .max() ?? 0
        let pad: CGFloat
        switch bgStyle {
        case .thought:                  pad = 2 + 2
        case .box:                      pad = 18   // pill: extra side room for its round ends
        case .speech, .rectangle:       pad = 12
        case .none:                     pad = 5
        }
        let fitted = ceil(widest) + 2 + size * Self.fitOverhangFraction
        // Whole bubble (text + fixed pad + proportional extra) stays within 0.66.
        let maxText = (0.66 * canvasWidth - 2 * pad) / (1 + 2 * Self.bubbleExtraFactors(for: bgStyle).h)
        let minText = min(0.92, 80 / canvasWidth) * canvasWidth
        var textWidth = max(minText, min(fitted, maxText))
        if bgStyle == .thought {
            // The cloud is widened well beyond the text (see bubbleExtraPadding), so the 3% above
            // is far too small. Find the widest text block whose finished cloud still fits in 0.66.
            let limit = 0.66 * canvasWidth
            func cloudWidth(_ w: CGFloat) -> CGFloat { w + 2 * (4 + bubbleExtraPadding(boxWidth: w, scale: 1).width) }
            if cloudWidth(textWidth) > limit {
                var lo = minText, hi = textWidth
                for _ in 0..<14 {
                    let mid = (lo + hi) / 2
                    if cloudWidth(mid) <= limit { lo = mid } else { hi = mid }
                }
                textWidth = lo
            }
        }
        normalizedWidth = textWidth / canvasWidth
    }

    // Narrowest normalizedWidth at which the longest line fits on one line
    // (no wrapping), using the same measurement as autoFitWidth(). The Width
    // slider caps at this so widening past it snaps back instead of adding
    // empty space. nil for blank text or legacy overlays with no canvasWidth.
    func fittedWidthFraction() -> CGFloat? {
        guard !text.isEmpty, canvasWidth > 0 else { return nil }
        let size = min(fontSize, 120)
        let font = UIFont(name: resolvedFontName, size: size) ?? UIFont.systemFont(ofSize: size)
        let widest = text.components(separatedBy: .newlines)
            .map { ($0 as NSString).size(withAttributes: [.font: font, .kern: effectiveSpacing]).width }
            .max() ?? 0
        return (ceil(widest) + 2 + size * Self.fitOverhangFraction) / canvasWidth
    }

    init(at position: CGPoint = CGPoint(x: 0.5, y: 0.5), canvasWidth: CGFloat = 0) {
        id                 = UUID()
        text               = ""
        normalizedPosition = position
        normalizedWidth    = 0.5
        fontName           = "ComicNeue-Bold"
        fontSize           = 54   // 25% up the 32...120 Size slider
        self.canvasWidth   = canvasWidth
        textColor          = .black
        bgStyle            = .box
        bgColor            = .white
        tailFlippedV       = false
        rotation           = 0
        isBold             = true
        isItalic           = false
    }
}

// MARK: - Shared bubble content (used by both the live editor and the print bake)
//
// Building the Text+padding+background composition ONCE here and reusing it
// in both the live editor (TextOverlayItemView) and the print bake
// (PostcardFrontCanvas) — rather than each independently re-deriving the
// same formula at two different absolute point sizes — is what guarantees
// the two can never drift apart: the exact same CoreText layout pass runs
// in both places (same literal font-size number), just displayed at
// different final scales by the caller (the editor wraps this in a
// .scaleEffect to shrink it back down to on-screen size; the bake doesn't
// need to, since ImageRenderer captures it at its native size). Text
// line-wrapping is NOT perfectly scale-invariant across very different
// absolute point sizes (font hinting/grid-fitting rounds glyph widths more
// at small sizes) — two independent Text layouts at e.g. 18pt vs 79pt can
// wrap differently even at an identical proportional width, which is
// exactly the bug this sidesteps.
// Halo as a ring of offset text copies in the halo color (same technique as
// the Greetings badge). The old version stacked 12 zero-radius .shadow()
// modifiers, each needing an offscreen layer at print scale; with a large
// font that exhausted memory and iOS killed the app (signal 9). Plain text
// copies draw directly with no offscreen layers. Two rings: the inner one
// fills the counters of open letters, the outer one sets the thickness.
private struct HaloFlatten: ViewModifier {
    let active: Bool
    let isWhite: Bool
    func body(content: Content) -> some View {
        if !active {
            content
        } else if isWhite {
            content.brightness(1)
        } else {
            content.colorMultiply(.black)
        }
    }
}

private struct HaloRing<Content: View>: View {
    let color: Color
    // Whether `color` is white (otherwise black); see the brightness note below.
    let isWhite: Bool
    // The caption text contains a color emoji (see below).
    let hasEmoji: Bool
    let unit: CGFloat
    let content: Content

    var body: some View {
        ZStack {
            ForEach(Array(haloRingOffsets.enumerated()), id: \.offset) { _, o in
                content
                    .foregroundColor(color)
                    .offset(x: o.0 * unit, y: o.1 * unit)
            }
        }
        // Color emoji ignore foregroundColor and draw in their own colors, so
        // the copies alone would be offset colored emoji, not an outline. For
        // text WITH emoji, one pass over the whole ring flattens every pixel
        // (emoji too) to a white or black silhouette, keeping the shape.
        // Plain text gets no filter at all: the copies are already in the
        // halo color, and a brightness filter rendered the black halo hot
        // pink when the card was rendered to an image (thumbnails / send).
        .compositingGroup()
        .modifier(HaloFlatten(active: hasEmoji, isWhite: isWhite))
    }
}

struct TextOverlayBubbleView: View {
    let overlay: TextOverlay
    // Multiplies every absolute-pt constant below (font size, padding, tail
    // height, corner radius, outline width) — pass 1 for "editor-native"
    // sizing, or (targetCanvasWidth / overlay.canvasWidth) to lay out at
    // print scale.
    let scale: CGFloat
    // Already-scaled absolute width, i.e. overlay.normalizedWidth * the
    // same reference canvas width `scale` was computed against.
    let boxWidth: CGFloat

    // Capped at 36 (the edit panel's slider max) regardless of what's
    // stored on the overlay — a safety net for any pre-existing overlay
    // saved before this cap existed. CoreText line-wrapping gets unreliable
    // at very large absolute point sizes (scaledFontSize can otherwise run
    // well past 100-150pt once `scale` — the editor-to-print multiplier,
    // often 6-9x — is applied), which read as wrapping just silently
    // stopping above some threshold.
    private var scaledFontSize: CGFloat { min(overlay.fontSize, 120) * scale }

    // SwiftUI's Font.custom(name:size:) doesn't reliably size custom fonts
    // when rendered through ImageRenderer (the print bake) — it comes out a
    // different size than the identical request rendered live in the editor,
    // even though the point size passed in is provably identical (confirmed
    // via debug instrumentation: same scaledFontSize in both, only the
    // ImageRenderer-rendered text came out wrong). Resolving a concrete
    // UIFont ourselves and wrapping it sidesteps whatever SwiftUI/ImageRenderer
    // does differently with the by-name font descriptor lookup.
    private var textFont: Font {
        if let uiFont = UIFont(name: overlay.resolvedFontName, size: scaledFontSize) {
            return Font(uiFont)
        }
        return .system(size: scaledFontSize)
    }

    private var topPad: CGFloat {
        overlay.tailFlippedV ? overlay.tailReserve(boxWidth: boxWidth, scale: scale) : 0
    }
    private var botPad: CGFloat {
        overlay.tailFlippedV ? 0 : overlay.tailReserve(boxWidth: boxWidth, scale: scale)
    }
    // The thought bubble's scalloped cloud edge dips inward of its bounding
    // box between bumps, so text needs extra clearance beyond the plain
    // box/speech-bubble padding to stay clear of the outline.
    private var cloudExtraHPadding: CGFloat { (overlay.bgStyle == .thought ? 2 : 0) * scale }
    private var cloudExtraVPadding: CGFloat { (overlay.bgStyle == .thought ? 2 : 0) * scale }
    // Halo thickness multiplier: TextOverlay.haloThickness (shared with the arc).

    private var extraPad: CGSize { overlay.bubbleExtraPadding(boxWidth: boxWidth, scale: scale) }
    private var basePadH: CGFloat {
        switch overlay.bgStyle {
        case .thought:       return 2 * scale
        case .box:           return 24 * scale   // pill: extra side room for its round ends
        case .speech:        return 15 * scale   // a touch more side room so letters clear the oval's curve
        case .rectangle:     return 12 * scale
        case .none:          return 5 * scale + overlay.glyphOverhang(scale: scale)
        }
    }
    private var basePadV: CGFloat {
        switch overlay.bgStyle {
        case .thought:       return 2 * scale
        case .box, .speech, .rectangle:  return 12 * scale
        case .none:          return 4 * scale + overlay.glyphOverhang(scale: scale) * 0.75
        }
    }

    var body: some View {
        if let arcLayout = overlay.arcLayout(
            boxWidth: boxWidth, scale: scale,
            haloMargin: overlay.arcHaloMargin(scale: scale)) {
            ArcTextView(overlay: overlay, layout: arcLayout, scale: scale)
        } else {
            straightBody
        }
    }

    private var straightBody: some View {
        ZStack {
            // Halo — the "Get Inspired" label's technique (see blackHalo() in
            // ChoosePhotoStepView): stacked zero-blur shadows at small offsets,
            // which fill the counters of open letters solid and give a crisp
            // outline. Its offsets were tuned on 22pt text, so they're scaled
            // by scaledFontSize / 22 to track the size slider and the
            // editor→print scale. Skipped entirely when off (the default).
            // Drawn as its own layer in the halo color (text + shadows all in
            // that color), with the real text stacked on top, so the halo can
            // never end up in front of the glyphs.
            if overlay.haloEnabled && overlay.bgStyle == .none {
                HaloRing(color: overlay.haloColor,
                         isWhite: overlay.haloIsWhite,
                         hasEmoji: overlay.text.unicodeScalars.contains { $0.properties.isEmojiPresentation || $0.value == 0xFE0F },
                         unit: scaledFontSize / 22 * TextOverlay.haloThickness,
                         content: textView)
            }
            containerText
        }
        .padding(.horizontal, basePadH + cloudExtraHPadding + extraPad.width)
        .padding(.top,    basePadV + cloudExtraVPadding + extraPad.height + topPad)
        .padding(.bottom, basePadV + cloudExtraVPadding + extraPad.height + botPad)
        .background(bgShape)
    }

    // Every halo copy plus the real text share this exact same
    // font/alignment/frame/fixedSize pipeline (only foregroundColor/offset
    // differ per copy) — this is what guarantees all of them wrap
    // identically. Modifier order matters: .frame(width:) applied directly
    // here BEFORE the outer ZStack's padding/background, not after — an
    // outer .frame wrapping padding+background proposes a narrower width
    // down to Text than this does for the mathematically "same"
    // normalizedWidth, causing an earlier/different wrap point.
    // Only containerless and rectangle captions can be justified; with a container the text stays centered.
    private var effectiveAlignment: CaptionAlignment {
        (overlay.bgStyle == .none || overlay.bgStyle == .rectangle) ? overlay.alignment : .center
    }

    // Captions with a container draw their text with the same layout as containerless ones
    // (arcLayout, flat and centered), so Lines and Spacing behave identically. Plain Text is only
    // the fallback for an empty caption.
    @ViewBuilder
    private var containerText: some View {
        if overlay.bgStyle != .none,
           let layout = overlay.arcLayout(boxWidth: boxWidth, scale: scale, haloMargin: 0, inContainer: true) {
            ArcTextView(overlay: overlay, layout: layout, scale: scale)
                .frame(width: boxWidth)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            textView
                .foregroundColor(overlay.textColor)
        }
    }

    private var textView: some View {
        Text(overlay.text.isEmpty ? " " : overlay.text)
            .font(textFont)
            .tracking(overlay.effectiveSpacing * scale)
            .lineSpacing(UIFont(name: overlay.resolvedFontName, size: scaledFontSize).map { overlay.lineSpacingDelta(for: $0) } ?? 0)
            .multilineTextAlignment(effectiveAlignment.textAlignment)
            .frame(width: boxWidth, alignment: effectiveAlignment.frameAlignment)
            // Keeps width authoritative (wrapping still happens at
            // boxWidth) but forces height to Text's true intrinsic
            // (multi-line) height regardless of what an ambient ancestor
            // proposes. Needed because this view is often laid out at a
            // much larger print-equivalent scale inside a container sized
            // to the small on-screen editor canvas (see TextOverlayItemView,
            // which shrinks the result back down via .scaleEffect AFTER
            // this lays out) — Text treats an insufficient height proposal
            // as a cue to truncate rather than overflow, so without this it
            // silently truncates to a single line once the true wrapped
            // height exceeds that small ambient proposal.
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var bgShape: some View {
        switch overlay.bgStyle {
        case .none:
            Color.clear
        case .box:
            RoundedRectangle(cornerRadius: 999 * scale)
                .fill(overlay.bgColor)
                .overlay {
                    if overlay.borderEnabled {
                        RoundedRectangle(cornerRadius: 999 * scale).stroke(overlay.borderColor, lineWidth: 3 * scale)
                    }
                }
        case .rectangle:
            RoundedRectangle(cornerRadius: 10 * scale)
                .fill(overlay.bgColor)
                .overlay {
                    if overlay.borderEnabled {
                        RoundedRectangle(cornerRadius: 10 * scale).stroke(overlay.borderColor, lineWidth: 3 * scale)
                    }
                }
        case .speech:
            // Unlike the old body+tail-as-two-subpaths version, the traced
            // SVG artwork is ONE continuous outer contour, so a plain
            // .stroke() now draws a clean, correctly-offset outline with no
            // seam — including on concave curves (like the tail's inner
            // edge), which the old inflate/fill-behind trick got wrong
            // there: scaling the whole shape from its bounding box doesn't
            // push a concave edge outward along its own local normal the
            // way a true stroke does.
            let bubble = SpeechBubbleShape(tailPosition: overlay.tailHPosition, tailOnBottom: !overlay.tailFlippedV, scale: scale)
            bubble
                .fill(overlay.bgColor)
                .overlay {
                    if overlay.borderEnabled {
                        bubble.stroke(overlay.borderColor, lineWidth: 3 * scale)
                    }
                }
        case .thought:
            // Same inflate/fill-behind reasoning as .speech above — a plain
            // .stroke() on the cloud would draw each circle's full boundary,
            // including lines cutting through the interior union. Border
            // off just means skipping the inflated black copy entirely,
            // leaving the plain bg-colored cloud with no rim.
            // No left/right tail control for thought bubbles — always dead
            // center — but up/down still selects top vs bottom.
            ZStack {
                if overlay.borderEnabled {
                    ThoughtBubbleShape(tailOnBottom: !overlay.tailFlippedV, inflate: 3, scale: scale)
                        .fill(overlay.borderColor)
                }
                ThoughtBubbleShape(tailOnBottom: !overlay.tailFlippedV, scale: scale)
                    .fill(overlay.bgColor)
            }
        }
    }
}

// MARK: - Speech Bubble Shape
//
// The shape fills the entire rect. The bubble occupies all but `tailHeight` points
// on the tail side; the triangle protrudes into that reserved space.
// tailPosition – left/center/right placement of the triangle along the base
// tailOnBottom – tail hangs below the bubble (false = tail points upward)

struct SpeechBubbleShape: Shape {
    var tailPosition: TailHPosition = .left
    var tailOnBottom: Bool = true
    // When > 0, draws an inflated black copy behind the normal (inflate: 0)
    // colored copy, both filled (never stroked) — see ThoughtBubbleShape's
    // comment for why plain .stroke() doesn't work for this seamless-outline
    // trick. Expressed in editor-native points, scaled by `scale` like
    // everything else.
    var inflate: CGFloat = 0
    var scale: CGFloat = 1
    private static let baseTailHeight: CGFloat = 16
    static func tailHeight(scale: CGFloat) -> CGFloat { baseTailHeight * scale }
    // Tail height as a fraction of the oval body's height in the traced art
    // below (body ≈ 261.6 units tall, tail ≈ 61 units → 0.233). See
    // TextOverlay.tailReserve.
    static let tailToBodyRatio: CGFloat = 0.233

    // Hand-traced speech-bubble artwork (outer silhouette only — the source
    // SVG's second subpath is an inner contour of opposite winding used to
    // render a hollow outline-only stroke as one filled shape; we want a
    // SOLID fill behind the text instead, so only the first (outer) subpath
    // is kept here, and the black outline is produced separately via the
    // `inflate` fill-behind trick above, matching every other bubble style).
    // Canonical orientation as traced: tail hanging off the bottom, leaning
    // right — matched to (tailOnBottom: true, tailPosition: .right) below;
    // every other combination is a mirror of this one path, never a
    // separately re-derived shape.
    private static let rawPathD = "m -1204.8253,-348.45271 c 15.8343,-16.13215 25.4152,-37.21463 32.6937,-58.34632 -56.3216,-8.84838 -115.3405,-30.35823 -150.1,-78.10221 -21.4603,-28.73559 -21.355,-70.29174 -0.3488,-99.23463 32.3863,-45.93704 88.4909,-67.54108 142.0048,-76.84005 72.0644,-11.29981 149.8975,-3.14689 213.29756,34.8694 28.16925,19.04667 56.12022,45.55334 60.02066,81.24608 5.88859,43.29905 -26.03284,80.69483 -60.90096,101.78265 -42.35326,26.07186 -92.26076,36.41748 -141.32626,39.86364 -26.0471,25.86359 -55.4567,52.32759 -92.494,59.67099 -8.9468,0.26522 -10.5303,1.82914 -2.8467,-4.90955 z"
    // Reuses the project's existing SVG path-data parser (BurstCaptionOverlay.swift) —
    // same M/m L/l C/c Z/z subset it already loads burst shapes with.
    private static let baseCGPath: CGPath? = SVGPathParser.parse(rawPathD)
    private static let baseBounds: CGRect = baseCGPath?.boundingBoxOfPath ?? .zero

    func path(in rect: CGRect) -> Path {
        guard let cgPath = Self.baseCGPath else { return Path() }
        let b = Self.baseBounds
        guard b.width > 0, b.height > 0 else { return Path(cgPath) }

        let infl = inflate * scale
        let target = rect.insetBy(dx: -infl, dy: -infl)

        // Map the artwork's own bounding box onto the target rect —
        // non-uniform scale, so it stretches to fit whatever aspect ratio
        // the current text box needs, the same way the previous procedural
        // shapes filled their rect.
        var t = CGAffineTransform(translationX: -b.minX, y: -b.minY)
        t = t.concatenating(CGAffineTransform(scaleX: target.width / b.width, y: target.height / b.height))
        t = t.concatenating(CGAffineTransform(translationX: target.minX, y: target.minY))

        // Mirror around the target rect's center for the other 3
        // tailOnBottom/tailPosition combinations — flipping the one
        // canonical asset, like flipping an SVG, rather than tracing a
        // second variant that could drift out of sync with the first.
        let sx: CGFloat = tailPosition == .left ? -1 : 1
        let sy: CGFloat = tailOnBottom ? 1 : -1
        if sx != 1 || sy != 1 {
            let cx = target.midX, cy = target.midY
            t = t.concatenating(CGAffineTransform(translationX: -cx, y: -cy))
            t = t.concatenating(CGAffineTransform(scaleX: sx, y: sy))
            t = t.concatenating(CGAffineTransform(translationX: cx, y: cy))
        }

        return Path(cgPath.copy(using: &t) ?? cgPath)
    }
}

// MARK: - Thought Bubble Shape
//
// No left/right tail control — always dead center. Up/down still controls
// whether the tail comes from the top or bottom. No tilt on the tail line
// itself (not even the cloud body's own -8° whole-cloud tilt; the tail
// hangs true-vertical in the image's own coordinate frame regardless of how
// the cloud above it is tilted).
// tailOnBottom – tail hangs below the cloud (false = above)

struct ThoughtBubbleShape: Shape {
    var tailOnBottom: Bool = true
    // When > 0, every circle making up the cloud (body + tail dots) is
    // grown by this many points around its own center. Drawing an
    // `inflate`d black copy of this same shape BEHIND the normal (inflate:
    // 0) colored copy — both filled, never stroked — produces a clean rim
    // outline around the true outer silhouette with no interior seams,
    // since .fill() never draws lines at internal overlaps the way
    // .stroke() does (stroking each circle's full boundary would draw
    // visible lines cutting through the union's interior).
    var inflate: CGFloat = 0
    // Same role/rationale as SpeechBubbleShape.scale — see that shape's
    // comment. Note: the cloud BODY (cloudBody below) already self-scales
    // proportionally to whatever bubbleRect it's given (aspect-fill from a
    // fixed design size), so it needs no extra scaling here — only the tail
    // dots and `inflate`, which are literal editor-native point offsets,
    // need multiplying by `scale`.
    var scale: CGFloat = 1
    private static let baseTailHeight: CGFloat = 80  // grown to fit 5 dots at 2x size
    static func tailHeight(scale: CGFloat) -> CGFloat { baseTailHeight * scale }

    func path(in rect: CGRect) -> Path {
        let tailH = Self.tailHeight(scale: scale)
        let infl = inflate * scale
        let bubbleRect: CGRect
        if tailOnBottom {
            bubbleRect = CGRect(x: rect.minX, y: rect.minY,
                                width: rect.width, height: rect.height - tailH)
        } else {
            bubbleRect = CGRect(x: rect.minX, y: rect.minY + tailH,
                                width: rect.width, height: rect.height - tailH)
        }
        var path = Self.cloudBody(in: bubbleRect, inflate: infl)

        // The dot chain anchors to the CLOUD's own actual rendered extent
        // (cloudRect — the aspect-filled bounding box, which commonly
        // overflows past bubbleRect on one axis; see cloudRect(for:)), not
        // to bubbleRect itself. bubbleRect is just whatever shape the text
        // box happens to be; the cloud silhouette rarely lines up with its
        // edges exactly, so anchoring to bubbleRect could leave the tail
        // floating away from the cloud, or buried inside it, depending on
        // how the text box's aspect ratio compares to the cloud's design
        // ratio. Anchoring to the cloud's real edge keeps the tail visually
        // attached regardless of the text box's shape.
        let cloud = Self.cloudRect(for: bubbleRect)

        // Nudged slightly left of dead center (not perfectly centered — a
        // tad off looks more natural) — no left/right control, no tilt
        // (not even the cloud body's own -8° whole-cloud tilt; this hangs
        // true-vertical in the image's own frame). Built as a perfectly
        // straight vertical line running from the anchor point toward
        // whichever side the tail is on.
        let anchorX = cloud.midX - cloud.width * 0.05
        // Pulled in from the cloud's edge by the largest dot's own radius
        // (20pt diameter / 2 = 10pt), same "pull the join point INTO the
        // body" idea used elsewhere (see SpeechBubbleShape's `overlap`) —
        // keeps the chain visually connected to the cloud instead of
        // starting right at its outer boundary.
        let largestDotRadius: CGFloat = 10 * scale
        let anchorY = tailOnBottom ? cloud.maxY - largestDotRadius : cloud.minY + largestDotRadius

        func dot(dy: CGFloat, size: CGFloat) -> CGRect {
            let sz = size * scale
            let center = CGPoint(x: anchorX, y: anchorY + dy * scale)
            return CGRect(x: center.x - sz / 2, y: center.y - sz / 2, width: sz, height: sz)
                .insetBy(dx: -infl, dy: -infl)
        }

        // 4 dots — largest closest to the cloud, tapering down/up as they
        // trail away (the 5th/smallest/farthest dot was imperceptible and
        // got dropped). Gaps between dots scale with the dots themselves
        // (doubling radius without doubling the gap between centers is
        // what caused them to overlap earlier).
        let sizes: [CGFloat] = [20, 14, 8, 6]
        let dyBottom: [CGFloat] = [1, 25, 43, 57]
        let dyTop: [CGFloat] = [-1, -25, -43, -57]

        for i in 0..<sizes.count {
            path.addEllipse(in: dot(dy: tailOnBottom ? dyBottom[i] : dyTop[i], size: sizes[i]))
        }

        return path
    }

    // Puffy-cloud silhouette: 5 ellipses traced from a reference 5-circle
    // cloud arrangement, laid out once in a fixed "design space" and scaled
    // as ONE rigid unit into bubbleRect (aspect-fill — a single uniform
    // scale factor for both axes, never independent x/y stretching). This
    // is why resizing the overlay grows/moves all 5 shapes in lockstep
    // instead of them drifting apart — same effect as scaling one embedded
    // image. Every adjacent pair's center distance is deliberately kept
    // well under the sum of their radii so there's real overlap (not just a
    // near-touch) — an earlier version had a gap in the middle because two
    // of the traced shapes didn't actually overlap.
    // Whole-cloud tilt applied in cloudBody below — shared so the tail dot
    // chain (path(in:)) can correct its own anchor position/angle to match.
    private static let cloudTiltDegrees: CGFloat = -8
    private static let cloudDesignSize = CGSize(width: 605, height: 380)
    // Numbered clockwise from top (2=top-right, 5=left), matching how the
    // user references them. 1 (top), 3 (bottom-right), 4 (bottom-center)
    // all removed — down to 2 ellipses total.
    private static let cloudDesignEllipses: [(cx: CGFloat, cy: CGFloat, rx: CGFloat, ry: CGFloat, rotationDeg: CGFloat)] = [
        (350, 198.66, 236.25, 166.36, 10),  // 2: top-right — wide/flat, +10°, nudged down (ry +25%, +25% again; rx -10%)
        (150, 185, 155,   143,   0),  // 5: left (ry +25%, +10%)
    ]

    // The cloud's actual rendered bounding box — bubbleRect aspect-FILLED
    // (scaled by whichever axis needs more scale so the cloud always fully
    // covers bubbleRect, then centered), so this commonly overflows past
    // bubbleRect on one axis. This is the box the tail dot chain anchors to
    // (see path(in:)), not bubbleRect itself.
    private static func cloudRect(for bubbleRect: CGRect) -> CGRect {
        let scale = max(bubbleRect.width / cloudDesignSize.width,
                         bubbleRect.height / cloudDesignSize.height)
        let scaledSize = CGSize(width: cloudDesignSize.width * scale, height: cloudDesignSize.height * scale)
        let offsetX = bubbleRect.minX + (bubbleRect.width  - scaledSize.width)  / 2
        let offsetY = bubbleRect.minY + (bubbleRect.height - scaledSize.height) / 2
        return CGRect(origin: CGPoint(x: offsetX, y: offsetY), size: scaledSize)
    }

    private static func cloudBody(in bubbleRect: CGRect, inflate: CGFloat = 0) -> Path {
        var path = Path()

        // Aspect-fill: scale by whichever axis needs MORE scale so the
        // traced cloud always fully covers bubbleRect (text never pokes
        // outside it) — the tradeoff is slight overflow past bubbleRect on
        // the other axis, which is fine for a background shape.
        let cloud = cloudRect(for: bubbleRect)
        let scale = cloud.width / cloudDesignSize.width
        let offsetX = cloud.minX
        let offsetY = cloud.minY

        for e in cloudDesignEllipses {
            let rx = e.rx * scale + inflate
            let ry = e.ry * scale + inflate
            let cx = offsetX + e.cx * scale
            let cy = offsetY + e.cy * scale
            // Built centered at the origin, in its own local space, so
            // rotating around its own center is a plain rotate — then
            // translated out to (cx, cy).
            var ellipse = Path(ellipseIn: CGRect(x: -rx, y: -ry, width: rx * 2, height: ry * 2))
            var t = CGAffineTransform.identity
            t = t.translatedBy(x: cx, y: cy)
            t = t.rotated(by: e.rotationDeg * .pi / 180)
            ellipse = ellipse.applying(t)
            path.addPath(ellipse)
        }

        // Whole-cloud tilt — rotate the already-composed path (not each
        // ellipse individually) around bubbleRect's own center so the
        // 5-shape arrangement rotates as one rigid unit.
        let pivot = CGPoint(x: bubbleRect.midX, y: bubbleRect.midY)
        var transform = CGAffineTransform.identity
        transform = transform.translatedBy(x: pivot.x, y: pivot.y)
        transform = transform.rotated(by: cloudTiltDegrees * .pi / 180)
        transform = transform.translatedBy(x: -pivot.x, y: -pivot.y)
        path = path.applying(transform)

        return path
    }
}


/// Justification choices for a containerless caption.
enum CaptionAlignment: String, CaseIterable {
    case left, center, right

    var textAlignment: TextAlignment {
        switch self {
        case .left:   return .leading
        case .center: return .center
        case .right:  return .trailing
        }
    }
    var frameAlignment: Alignment {
        switch self {
        case .left:   return .leading
        case .center: return .center
        case .right:  return .trailing
        }
    }
    /// SF Symbol for the editor's icon buttons.
    var symbol: String {
        switch self {
        case .left:   return "text.alignleft"
        case .center: return "text.aligncenter"
        case .right:  return "text.alignright"
        }
    }
}
