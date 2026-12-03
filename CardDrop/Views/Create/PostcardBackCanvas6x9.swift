import SwiftUI
import Combine

// MARK: - Postcard Back Canvas (6x9 alternate layout)
//
// Alternate LOB-print-only cardback for the 6x9 postcard (9"x6" landscape
// trim) — built alongside PostcardBackCanvas.swift (the existing 4x6/6x4
// design) rather than replacing it. The two sizes have genuinely different
// no-ink zone geometry (per LOB's own templates) AND a different branding
// placement: here the band sits top-right, stacked directly above the
// no-ink zone (matching/flush its width and right edge), instead of
// bottom-left like the 4x6 back. That's a structurally different message
// polygon too (one obstacle column on the right vs. two separate notches),
// so this is kept as a fully independent view/file rather than a branch
// inside the existing one — nothing here can affect the 4x6 back.
//
// Not yet wired into CardRenderer/the send flow/draft model — same
// "prep, not connected yet" status as PostcardBackCanvas's own `forLOB` flag,
// since the LOB submission step (and any postcard-size choice) doesn't
// exist yet.
struct PostcardBackCanvas6x9: View {
    @ObservedObject var draft: PostcardDraft
    let size: CGSize
    let qr1Image: UIImage?
    let qr2Image: UIImage?
    var forLOB: Bool = false

    // LOB's 6x9 template (9"x6" landscape trim): 4" x 2.375" ink-free zone,
    // inset 0.15" from the right edge and 0.125" from the bottom edge.
    // Expressed as fractions of card width/height (not raw inches) so this
    // stays correct if `size` is ever rendered at something other than the
    // 450 DPI / 4050x2700 this was designed against.
    private let inkFreeWidthFraction:  CGFloat = 4.0    / 9.0
    private let inkFreeHeightFraction: CGFloat = 2.375  / 6.0
    private let inkFreeRightInset:     CGFloat = 0.15   / 9.0
    private let inkFreeBottomInset:    CGFloat = 0.125  / 6.0

    private let borderWidth: CGFloat = 54

    var body: some View {
        let w  = size.width
        let h  = size.height

        // No-ink zone (LOB address block) — anchored from the card's right
        // and bottom edges, same corner-anchoring approach as the 4x6 back.
        let noInkWidth  = w * inkFreeWidthFraction
        let noInkHeight = h * inkFreeHeightFraction
        let noInkLeft   = w * (1 - (inkFreeWidthFraction + inkFreeRightInset))
        let noInkTop    = h * (1 - (inkFreeHeightFraction + inkFreeBottomInset))

        // Branding band — same absolute size as the 4x6 back's band (not
        // rescaled to the no-ink zone's width). Positioned so its
        // bottom-right corner sits 18px above and 18px to the left of the
        // no-ink zone's top-right corner.
        // Band's actual drawn position, from MessagePolygon.sixByNine — the
        // same position for PRINT and SCRIPT: right edge 40px inside the
        // no-ink zone's right edge, in the card's top-right corner with equal
        // top and right padding.
        let geometry = MessagePolygon.sixByNine(font: draft.messageFont, size: size, scale: draft.messageFontScale)
        let bandOffsetX = geometry.bandOffsetX
        let bandOffsetY = geometry.bandOffsetY

        ZStack(alignment: .topLeading) {
            Color.white

            BrandingBand6x9(qr2Image: qr2Image)
                .offset(x: bandOffsetX, y: bandOffsetY)

            let message = MessageLayout.cleaned(draft.message)   // keeps a leading line break
            if !message.isEmpty {
                MessagePolygonLabel6x9(
                    text: message,
                    polygon: geometry.polygon,
                    fontStyle: draft.messageFont
                )
            }

            // Digital-only ink-free-zone content — skipped for a physical
            // LOB send, which needs this area blank for the mailing address.
            if !forLOB {
                InkZoneContent6x9(
                    salutation: draft.greetingSalutation,
                    phrase: draft.phraseText,
                    closing: draft.greetingClosing,
                    zoneLeft: noInkLeft,
                    zoneTop: noInkTop,
                    zoneWidth: noInkWidth,
                    zoneHeight: noInkHeight,
                    cardWidth: w,
                    cardHeight: h,
                    fontStyle: draft.messageFont
                )
            }
        }
        .frame(width: w, height: h)
    }
}

// MARK: - Ink-free zone content (duplicated from PostcardBackCanvas's
// private InkZoneContent — same absolute tuning constants read fine against
// this zone since its HEIGHT is identical in inches to the 4x6 back's zone;
// only the width is more generous here)

private struct InkZoneContent6x9: View {
    let salutation: String
    let phrase: String
    let closing: String
    let zoneLeft: CGFloat
    let zoneTop: CGFloat
    let zoneWidth: CGFloat
    let zoneHeight: CGFloat
    let cardWidth: CGFloat
    let cardHeight: CGFloat
    // Only the font family varies with this — size/line-height are unchanged
    // between PRINT and SCRIPT for this text, same as the 4x6 back's
    // InkZoneContent.
    let fontStyle: CardbackMessageFont

    // Plain black, matches MessageLayout.inkColor.
    private let inkColor = Color.black
    private let inkUIColor = UIColor.black

    // Sizes per font (30Nov26): Typewriter text is ~30% wider than Script at the same size, so
    // Print is sized ~0.77x Script to look the same width.
    private var fontSize: CGFloat { fontStyle == .print ? 102 : 133 }
    private var inkLineHeight: CGFloat { fontStyle == .print ? 101 : 132 }
    private let phraseSideMargin: CGFloat = 250

    private var sharedFont: UIFont {
        UIFont(name: fontStyle.uiFontName, size: fontSize) ?? UIFont.systemFont(ofSize: fontSize)
    }

    var body: some View {
        // Balance the zone vertically when a line is missing. With no salutation (no "To"
        // nickname) the top is empty, so the phrase and the closing both move up. With no
        // closing (no "From" nickname) the bottom is empty, so the phrase moves down. With
        // neither, the phrase stays centered.
        let noSalutationShift: CGFloat = salutation.isEmpty ? 145 : 0
        // Where the phrase sits, up (-) or down (+) from the middle of the zone, for each
        // combination of a salutation (To) and a closing (From).
        // (To and From both: -40; To only: +30; From only: -145; neither: 0)
        let phraseShift: CGFloat = salutation.isEmpty
            ? (closing.isEmpty ? 0 : -145)
            : (closing.isEmpty ? 30 : -40)
        ZStack(alignment: .topLeading) {
            Rectangle()
                .fill(Color.gray.opacity(0.1))
                .frame(width: max(zoneWidth - 80, 0), height: max(zoneHeight - 80, 0))
                .position(x: zoneLeft + zoneWidth / 2, y: zoneTop + zoneHeight / 2)

            if !salutation.isEmpty {
                let salX = zoneLeft + 150
                let salY = zoneTop + 100
                let salFrameW = cardWidth - salX
                let salFrameH: CGFloat = 200
                InkTextCanvasLabel6x9(text: salutation, font: sharedFont, lineHeight: inkLineHeight, color: inkUIColor, alignment: .left)
                    .frame(width: salFrameW, height: salFrameH)
                    .rotationEffect(.degrees(-3), anchor: .leading)
                    .position(x: salX + salFrameW / 2, y: salY + salFrameH / 2)
            }
            if !phrase.isEmpty {
                InkTextCanvasLabel6x9(text: phrase, font: sharedFont, lineHeight: inkLineHeight, color: inkUIColor, alignment: .center)
                    .frame(width: max(zoneWidth - 2 * phraseSideMargin, 0), height: 400)
                    .rotationEffect(.degrees(-2))
                    .position(x: zoneLeft + zoneWidth / 2, y: zoneTop + zoneHeight / 2 + phraseShift)
            }
            if !closing.isEmpty {
                let closeX = zoneLeft + zoneWidth * 0.3
                let closeFrameW = cardWidth - closeX
                let closeFrameH: CGFloat = 200
                let closeBottomY = (zoneTop + zoneHeight) - 100 - noSalutationShift
                InkTextCanvasLabel6x9(text: closing, font: sharedFont, lineHeight: inkLineHeight, color: inkUIColor, alignment: .left)
                    .frame(width: closeFrameW, height: closeFrameH)
                    .rotationEffect(.degrees(-3), anchor: .leading)
                    .position(x: closeX + closeFrameW / 2, y: closeBottomY - closeFrameH / 2)
            }
        }
        .foregroundColor(inkColor)
        .frame(width: cardWidth, height: cardHeight)
    }
}

private struct InkTextCanvasLabel6x9: View {
    let text: String
    let font: UIFont
    let lineHeight: CGFloat
    let color: UIColor
    let alignment: NSTextAlignment

    var body: some View {
        Canvas { context, size in
            let style = NSMutableParagraphStyle()
            style.alignment = alignment
            style.minimumLineHeight = lineHeight
            style.maximumLineHeight = lineHeight

            let attrString = NSAttributedString(
                string: text,
                attributes: [
                    .font: font,
                    .foregroundColor: color,
                    .paragraphStyle: style
                ]
            )

            let framesetter = CTFramesetterCreateWithAttributedString(attrString)
            let constraint = CGSize(width: size.width, height: .greatestFiniteMagnitude)
            var fitSize = CTFramesetterSuggestFrameSizeWithConstraints(
                framesetter, CFRangeMake(0, 0), nil, constraint, nil
            )
            fitSize.height = min(fitSize.height, size.height)

            let originY = (size.height - fitSize.height) / 2
            let path = CGPath(rect: CGRect(x: 0, y: originY, width: size.width, height: fitSize.height), transform: nil)
            let ctFrame = CTFramesetterCreateFrame(framesetter, CFRangeMake(0, 0), path, nil)

            context.withCGContext { cgContext in
                cgContext.textMatrix = .identity
                cgContext.translateBy(x: 0, y: size.height)
                cgContext.scaleBy(x: 1, y: -1)
                CTFrameDraw(ctFrame, cgContext)
            }
        }
    }
}

// MARK: - Message area polygon (6x9)
//
// Two-zone stepped rectilinear region: Zone A (above the branding band) is
// wide open; Zone B (from the band's top edge down to the bottom margin)
// narrows once, to the band/no-ink-zone's shared left edge, clearing both
// in a single step since they're flush-stacked with identical width.
// Zones are computed fresh from live geometry in PostcardBackCanvas6x9.body
// (not hardcoded constants like the 4x6 back's), since the band's position
// is itself derived from the no-ink zone rather than a fixed value.

private struct MessagePolygonLabel6x9: View {
    let text: String
    let polygon: MessagePolygon
    let fontStyle: CardbackMessageFont

    // The message is drawn into a bitmap (1 px per card-back px), not a SwiftUI Canvas. At the
    // iPhone's 3x display scale a Canvas this size becomes a layer wider than the 8192 px GPU
    // texture limit (seen in the iPhone simulator: "RBLayer: unable to create texture") and
    // silently draws nothing. A bitmap has no such limit. Same drawing code as before, so
    // the print file is unchanged; the last result is cached so typing elsewhere doesn't redraw it.
    private static let bitmapCache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 2
        return cache
    }()

    private func bitmap() -> UIImage {
        let key = "\(text)|\(fontStyle)|\(String(describing: polygon))" as NSString
        if let cached = Self.bitmapCache.object(forKey: key) { return cached }
        let ctFrame = MessageLayout.layout(text: text, polygon: polygon, fontStyle: fontStyle).frame
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: polygon.maxX, height: polygon.maxY), format: format)
        let image = renderer.image { rendererContext in
            let cgContext = rendererContext.cgContext
            cgContext.saveGState()
            cgContext.textMatrix = .identity
            cgContext.translateBy(x: 0, y: polygon.maxY)
            cgContext.scaleBy(x: 1, y: -1)
            MessageLayout.draw(ctFrame, in: cgContext, polygon: polygon)
            cgContext.restoreGState()
        }
        Self.bitmapCache.setObject(image, forKey: key)
        return image
    }

    var body: some View {
        Image(uiImage: bitmap())
            .resizable()
            .frame(width: polygon.maxX, height: polygon.maxY)
    }
}

// MARK: - Stamp edge shape (duplicated from PostcardBackCanvas's private
// StampEdgeShape — mimics a postage stamp's perforated border)

private struct StampEdgeShape6x9: Shape {
    var scallopRadius: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let r = scallopRadius

        let horizontalScallops = max(1, Int((rect.width / (r * 2)).rounded()))
        let verticalScallops   = max(1, Int((rect.height / (r * 2)).rounded()))
        let horizontalStep = rect.width / CGFloat(horizontalScallops)
        let verticalStep   = rect.height / CGFloat(verticalScallops)

        path.move(to: CGPoint(x: rect.minX, y: rect.minY))

        for i in 0..<horizontalScallops {
            let x = rect.minX + CGFloat(i) * horizontalStep + horizontalStep / 2
            path.addArc(center: CGPoint(x: x, y: rect.minY), radius: r,
                        startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
        }
        for i in 0..<verticalScallops {
            let y = rect.minY + CGFloat(i) * verticalStep + verticalStep / 2
            path.addArc(center: CGPoint(x: rect.maxX, y: y), radius: r,
                        startAngle: .degrees(270), endAngle: .degrees(90), clockwise: false)
        }
        for i in 0..<horizontalScallops {
            let x = rect.maxX - (CGFloat(i) * horizontalStep + horizontalStep / 2)
            path.addArc(center: CGPoint(x: x, y: rect.maxY), radius: r,
                        startAngle: .degrees(0), endAngle: .degrees(180), clockwise: false)
        }
        for i in 0..<verticalScallops {
            let y = rect.maxY - (CGFloat(i) * verticalStep + verticalStep / 2)
            path.addArc(center: CGPoint(x: rect.minX, y: y), radius: r,
                        startAngle: .degrees(90), endAngle: .degrees(270), clockwise: false)
        }

        path.closeSubpath()
        return path
    }
}

// MARK: - Branding Band (duplicated from PostcardBackCanvas's private
// BrandingBand — identical internal design; only the width/height passed in
// at the call site differ, which scales the whole thing uniformly)

private struct BrandingBand6x9: View {
    let qr2Image: UIImage?
    private typealias M = BrandingBandMetrics

    var body: some View {
        ZStack(alignment: .topLeading) {
            // No background. Everything is left aligned: wordmark, QR (black) with "Scan to Reply"
            // beside it, then the tagline.
            CardDropWordmark(size: M.wordmarkSize, dropOffset: M.dropOffset, color: .brandBlue)
                .fixedSize()
                .offset(x: 0, y: -M.capTopInset)

            if let qr2 = qr2Image {
                Image(uiImage: qr2)
                    .interpolation(.none)
                    .resizable()
                    .frame(width: M.qrSize, height: M.qrSize)
                    .offset(x: M.qrX, y: M.qrTop)
            }

            (Text("On").font(.system(size: M.taglineSize, weight: .bold))
                + Text(".").font(.system(size: M.taglineSize, weight: .semibold))
                + Text("The").font(.system(size: M.taglineSize, weight: .bold))
                + Text(".").font(.system(size: M.taglineSize, weight: .semibold))
                + Text("FRIDGE").font(.custom("Inter-ExtraBold", size: M.taglineSize))
                + Text(".").font(.system(size: M.taglineSize, weight: .semibold)))
                .foregroundColor(.brandBlue)
                .fixedSize()
                .frame(width: M.coreWidth, alignment: .leading)
                .offset(x: 0, y: M.taglineTop)

            // "Scan to Reply", turned to read top to bottom, in a strip right of the QR,
            // centered on the QR's height.
            Text("Scan to Reply")
                .font(.system(size: M.scanSize, weight: .regular))
                .foregroundColor(.black)
                .fixedSize()
                .rotationEffect(.degrees(90))
                .position(x: M.stripCenterX, y: M.qrTop + M.qrSize / 2)
        }
        .frame(width: M.width, height: M.height, alignment: .topLeading)
    }
}
