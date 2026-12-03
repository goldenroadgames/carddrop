import SwiftUI
import Combine

struct PostcardBackCanvas: View {
    @ObservedObject var draft: PostcardDraft
    let size: CGSize
    let qr1Image: UIImage?
    let qr2Image: UIImage?
    // LOB physical-mail sends need this zone blank for the mailing address —
    // set true to skip the digital-only greeting/phrase/tint. No caller
    // passes true yet (the LOB submission step doesn't exist); this is prep
    // for that step, which will render its own back image with this set.
    var forLOB: Bool = false

    private let inkFreeWidthFraction:  CGFloat = 3.2835 / 6.0
    private let inkFreeHeightFraction: CGFloat = 2.375  / 4.0
    private let inkFreeRightInset:     CGFloat = 0.15   / 6.0
    private let inkFreeBottomInset:    CGFloat = 0.125  / 4.0

    private let borderWidth: CGFloat = 54

    var body: some View {
        let w  = size.width
        let h  = size.height
        let bw = borderWidth

        // Branding band — overlaps border on left and bottom (same blue,
        // so the overlap is seamless). Height set to a 4x6 h:w ratio
        // against the (unchanged) width, minus 56, then shifted down so
        // its bottom edge sits flush with the card's bottom edge — fully
        // overlapping the bottom border's full width instead of just 1px.
        //
        // BrandingBand's internal content (fonts, offsets, QR size, etc.)
        // is all tuned against this design size; bandScale shrinks the
        // whole rendered band uniformly afterward, so shrinking the box
        // scales everything inside it by the same proportion without
        // touching any of those internal constants individually.
        // Top-right corner, 1/4 in inside the trim at the top and the right.
        let bandX: CGFloat = w - BrandingBandMetrics.trimInset - BrandingBandMetrics.width
        let bandY: CGFloat = BrandingBandMetrics.trimInset

        // No-ink zone top-left corner (LOB ink-free area) — used to anchor
        // the hairline guides below.
        let noInkLeft = w * (1 - (inkFreeWidthFraction + inkFreeRightInset))
        let noInkTop  = h * (1 - (inkFreeHeightFraction + inkFreeBottomInset))

        ZStack(alignment: .topLeading) {
            Color.white

            // Branding band — no background; sized by BrandingBandMetrics.
            // Drawn at 70% on the 4x6. The scaling is anchored at the badge's top-right
            // corner, so that corner stays 1/4 in inside the trim.
            BrandingBand(qr2Image: qr2Image)
                .scaleEffect(BrandingBandMetrics.fourBySixScale, anchor: .topTrailing)
                .offset(x: bandX, y: bandY)

            // Message text — single stepped polygon covering the same area
            // the old three boxes covered (notched around QR1 top-right and
            // the branding band bottom-right).
            let message = MessageLayout.cleaned(draft.message)   // keeps a leading line break
            if !message.isEmpty {
                MessagePolygonLabel(
                    text: message,
                    polygon: .fourBySix(font: draft.messageFont, scale: draft.messageFontScale),
                    fontStyle: draft.messageFont
                )
            }

            // Digital-only ink-free-zone content: greeting (salutation top,
            // closing bottom) + standalone phrase, stacked between them.
            // Physical LOB sends need this zone blank for the mailing
            // address, so skip it entirely when forLOB is set.
            if !forLOB {
                InkZoneContent(
                    salutation: draft.greetingSalutation,
                    phrase: draft.phraseText,
                    closing: draft.greetingClosing,
                    zoneLeft: noInkLeft,
                    zoneTop: noInkTop,
                    zoneWidth: w * inkFreeWidthFraction,
                    zoneHeight: h * inkFreeHeightFraction,
                    cardWidth: w,
                    cardHeight: h,
                    fontStyle: draft.messageFont
                )
            }

            AddressHairlineGuides(
                noInkLeft: noInkLeft,
                noInkTop: noInkTop,
                bandTop: bandY,
                borderInsideRight: w - bw
            )
            .opacity(0)
        }
        .frame(width: w, height: h)
    }
}

// MARK: - Address hairline guides
//
// Marks the boundary of LOB's addressing area: a vertical line from the
// no-ink zone's top edge down to the branding band's top edge, and a
// horizontal line from the no-ink zone's top-left corner over to the
// inside edge of the border.
private struct AddressHairlineGuides: View {
    let noInkLeft: CGFloat
    let noInkTop: CGFloat
    let bandTop: CGFloat
    let borderInsideRight: CGFloat

    private let lineWidth: CGFloat = 3

    var body: some View {
        Rectangle()
            .fill(Color.black)
            .frame(width: lineWidth, height: bandTop - noInkTop)
            .offset(x: noInkLeft, y: noInkTop)

        Rectangle()
            .fill(Color.black)
            .frame(width: borderInsideRight - noInkLeft, height: lineWidth)
            .offset(x: noInkLeft, y: noInkTop)
    }
}

// MARK: - Ink-free zone content

private struct InkZoneContent: View {
    let salutation: String
    let phrase: String
    let closing: String
    // Zone origin/size, expressed in the SAME coordinate space as
    // cardWidth/cardHeight below (i.e. full-card coordinates) — not a
    // locally-offset sub-space. Every element below computes its position
    // as zoneLeft/zoneTop + a local margin, all within one flat ZStack, so
    // there's no separate nested coordinate space that could drift out of
    // sync with the rest of the card.
    let zoneLeft: CGFloat
    let zoneTop: CGFloat
    let zoneWidth: CGFloat
    let zoneHeight: CGFloat
    let cardWidth: CGFloat
    let cardHeight: CGFloat
    // Only the font family varies with this — its size/line-height stay the
    // same for both PRINT and SCRIPT (see PostcardDraft.CardbackMessageFont's
    // doc comment: unlike the message polygon, the greeting/phrase/closing
    // text needed no per-font size retuning between the two saved versions).
    let fontStyle: CardbackMessageFont

    // Plain black, matches MessageLayout.inkColor.
    private let inkColor = Color.black
    private let inkUIColor = UIColor.black

    // Sizes per font (30Nov26): Typewriter text is ~30% wider than Script at the same size, so
    // Print is sized ~0.77x Script to look the same width ("You got a CardDrop" fits one line).
    private var fontSize: CGFloat { fontStyle == .print ? 88 : 114 }
    private var inkLineHeight: CGFloat { fontStyle == .print ? 81 : 105 }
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
                InkTextCanvasLabel(text: salutation, font: sharedFont, lineHeight: inkLineHeight, color: inkUIColor, alignment: .left)
                    .frame(width: salFrameW, height: salFrameH)
                    .rotationEffect(.degrees(-3), anchor: .leading)
                    .position(x: salX + salFrameW / 2, y: salY + salFrameH / 2)
            }
            if !phrase.isEmpty {
                InkTextCanvasLabel(text: phrase, font: sharedFont, lineHeight: inkLineHeight, color: inkUIColor, alignment: .center)
                    .frame(width: max(zoneWidth - 2 * phraseSideMargin, 0), height: 400)
                    .rotationEffect(.degrees(-2))
                    .position(x: zoneLeft + zoneWidth / 2, y: zoneTop + zoneHeight / 2 + phraseShift)
            }
            if !closing.isEmpty {
                let closeX = zoneLeft + zoneWidth * 0.3
                let closeFrameW = cardWidth - closeX
                let closeFrameH: CGFloat = 200
                let closeBottomY = (zoneTop + zoneHeight) - 100 - noSalutationShift
                InkTextCanvasLabel(text: closing, font: sharedFont, lineHeight: inkLineHeight, color: inkUIColor, alignment: .left)
                    .frame(width: closeFrameW, height: closeFrameH)
                    .rotationEffect(.degrees(-3), anchor: .leading)
                    .position(x: closeX + closeFrameW / 2, y: closeBottomY - closeFrameH / 2)
            }
        }
        .foregroundColor(inkColor)
        .frame(width: cardWidth, height: cardHeight)
    }
}

// MARK: - Ink zone text label (Core Text — gives absolute line-height
// control and one shared rendering path for all three ink-zone texts, so
// there's no discrepancy between a Text-rendered element and a
// Canvas-rendered one)

private struct InkTextCanvasLabel: View {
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

// MARK: - Message area polygon
//
// Stepped rectilinear region, notched around the one remaining FIXED,
// independently-positioned obstacle that doesn't move when this polygon
// is retuned (QR1 was removed from the cardback, so Zone A/B merged into
// a single wide-open zone since there's no longer anything to clear up top):
//   No-ink zone (pink box): x ~1155–2646, y ~675–1746
// Zone boundaries are tied to that obstacle's edges, not arbitrary values:
//   Zone A: x 98–2570, y 58–675    (wide open, no top obstacle anymore)
//   Zone C: x 98–1170, y 675–1142  (narrows to clear the branding band)

// MARK: - Message label

private struct MessagePolygonLabel: View {
    let text: String
    let polygon: MessagePolygon
    let fontStyle: CardbackMessageFont

    var body: some View {
        Canvas { context, _ in
            let ctFrame = MessageLayout.layout(text: text, polygon: polygon, fontStyle: fontStyle).frame

            context.withCGContext { cgContext in
                cgContext.saveGState()
                cgContext.textMatrix = .identity
                cgContext.translateBy(x: 0, y: polygon.maxY)
                cgContext.scaleBy(x: 1, y: -1)
                MessageLayout.draw(ctFrame, in: cgContext, polygon: polygon)
                cgContext.restoreGState()
            }
        }
        .frame(width: polygon.maxX, height: polygon.maxY)
    }
}

// MARK: - Stamp edge shape

// A rectangle with semicircular notches cut inward along all four edges,
// evenly spaced to fit the rect's actual size — mimics a postage stamp's
// perforated border.
private struct StampEdgeShape: Shape {
    var scallopRadius: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let r = scallopRadius

        let horizontalScallops = max(1, Int((rect.width / (r * 2)).rounded()))
        let verticalScallops   = max(1, Int((rect.height / (r * 2)).rounded()))
        let horizontalStep = rect.width / CGFloat(horizontalScallops)
        let verticalStep   = rect.height / CGFloat(verticalScallops)

        path.move(to: CGPoint(x: rect.minX, y: rect.minY))

        // Top edge, left to right — notch dips down into the rect.
        for i in 0..<horizontalScallops {
            let x = rect.minX + CGFloat(i) * horizontalStep + horizontalStep / 2
            path.addArc(center: CGPoint(x: x, y: rect.minY), radius: r,
                        startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
        }

        // Right edge, top to bottom — notch dips left into the rect.
        for i in 0..<verticalScallops {
            let y = rect.minY + CGFloat(i) * verticalStep + verticalStep / 2
            path.addArc(center: CGPoint(x: rect.maxX, y: y), radius: r,
                        startAngle: .degrees(270), endAngle: .degrees(90), clockwise: false)
        }

        // Bottom edge, right to left — notch dips up into the rect.
        for i in 0..<horizontalScallops {
            let x = rect.maxX - (CGFloat(i) * horizontalStep + horizontalStep / 2)
            path.addArc(center: CGPoint(x: x, y: rect.maxY), radius: r,
                        startAngle: .degrees(0), endAngle: .degrees(180), clockwise: false)
        }

        // Left edge, bottom to top — notch dips right into the rect.
        for i in 0..<verticalScallops {
            let y = rect.maxY - (CGFloat(i) * verticalStep + verticalStep / 2)
            path.addArc(center: CGPoint(x: rect.minX, y: y), radius: r,
                        startAngle: .degrees(90), endAngle: .degrees(270), clockwise: false)
        }

        path.closeSubpath()
        return path
    }
}

// MARK: - Branding Band

private struct BrandingBand: View {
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
