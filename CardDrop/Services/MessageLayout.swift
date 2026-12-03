import UIKit
import CoreText

// Single source of truth for the cardback message polygon (4x6 and 6x9) and
// the Core Text layout of the message inside it. Both back canvases DRAW with
// this and MessageStepView MEASURES with it, so the editor's "does it fit /
// how full is it" answer can never disagree with what actually gets printed.

struct MessagePolygon {
    struct Zone {
        let yStart: CGFloat
        let yEnd: CGFloat
        let right: CGFloat
    }

    // Canvas frame the text is drawn in (also the Core Text path's flip height).
    let maxX: CGFloat
    let maxY: CGFloat
    // Left edge is constant across all zones, so the polygon only steps on
    // the right edge.
    let leftX: CGFloat
    let topY: CGFloat
    let zones: [Zone]
    let fontSize: CGFloat
    let lineHeight: CGFloat
    let startIndent: CGFloat
    // Each line is drawn a little left or right of the left edge, in a fixed pattern, so
    // the left edge looks hand-written. This is the largest shift in px; the text area is
    // narrowed by this much on both sides so shifted lines stay inside the polygon.
    var lineJitter: CGFloat = 0

    // Core Text's own coordinate space is bottom-up, so vertices are authored
    // as (x, maxY - topDownY) — flipping the path itself, not just the
    // CGContext at draw time.
    func path(from startTopY: CGFloat) -> CGPath {
        func pt(_ x: CGFloat, _ topDownY: CGFloat) -> CGPoint {
            CGPoint(x: x, y: maxY - topDownY)
        }
        let p = CGMutablePath()
        p.move(to: pt(leftX + lineJitter, startTopY))
        var lastZoneEnd = startTopY
        for zone in zones where zone.yEnd > startTopY {
            let top = max(zone.yStart, startTopY)
            p.addLine(to: pt(zone.right - lineJitter, top))
            p.addLine(to: pt(zone.right - lineJitter, zone.yEnd))
            lastZoneEnd = zone.yEnd
        }
        p.addLine(to: pt(leftX + lineJitter, lastZoneEnd))
        p.closeSubpath()
        return p
    }

    // The user's Font size slider scales the font AND line height together
    // (1 = the default size). The low end is set by scaleMin below; the top is scaleMax.
    // Lowest slider position: 12 pt (75 px at 450 dpi) for 4x6 Print, whose default is 109 px;
    // every card and font shrinks by the same share.
    static let scaleMin: CGFloat = 75.0 / 109.0
    /// Drafts saved before the slider existed were written at the old (pre +30%) size.
    static let scaleLegacy: CGFloat = 1 / 1.3
    static let scaleDefault: CGFloat = 1
    static let scaleMax: CGFloat = 1.6 / 1.3

    // Both cards use the same three-zone shape. Every margin is 1/4 in (112.5 px at 450 dpi)
    // inside the trim, and all zones share the same left edge:
    //   Zone 1: from the top down to 1/4 in below the branding band (top right); its right
    //           edge is 1/4 in left of the band.
    //   Zone 2: from there down to 1/8 in above the LOB address zone; its right edge is 1/4 in
    //           inside the trim.
    //   Zone 3: from 1/8 in above the address zone down to 1/4 in above the bottom trim; its
    //           right edge is 1/4 in left of the address zone.
    // If the band's bottom margin would run into the address zone (the 4x6 is only 4 in tall),
    // zone 2 has no height and the shape has two zones.
    private static func threeZone(w: CGFloat, h: CGFloat, addressLeft: CGFloat, addressTop: CGFloat,
                                  fontSize: CGFloat, lineHeight: CGFloat, jitter: CGFloat, bandScale: CGFloat = 1) -> MessagePolygon {
        let inset = BrandingBandMetrics.trimInset
        let bandLeft = w - inset - BrandingBandMetrics.width * bandScale
        let bandBottom = inset + BrandingBandMetrics.height * bandScale
        let topY = inset, maxY = h - inset, maxX = w - inset
        let y1 = bandBottom + inset        // zone 2 starts here
        let y2 = addressTop - inset / 2    // zone 3 starts 1/8 in above the address zone
        let bandRight = bandLeft - inset
        let addressRight = addressLeft - inset / 2   // 1/8 in from the address zone
        var zones: [Zone] = []
        if y1 <= y2 {
            zones = [
                Zone(yStart: topY, yEnd: y1, right: bandRight),
                Zone(yStart: y1,   yEnd: y2, right: maxX),
                Zone(yStart: y2,   yEnd: maxY, right: addressRight)
            ]
        } else {
            zones = [
                Zone(yStart: topY, yEnd: y2, right: bandRight),
                Zone(yStart: y2,   yEnd: maxY, right: addressRight)
            ]
        }
        return MessagePolygon(maxX: maxX, maxY: maxY, leftX: inset, topY: topY, zones: zones,
                              fontSize: fontSize, lineHeight: lineHeight, startIndent: 0, lineJitter: jitter)
    }

    // MARK: 4x6

    // The back is drawn 2700 x 1800 (6 x 4 in at 450 dpi). LOB's address zone is 3.2835 in wide
    // and 2.375 in tall, inset 0.15 in from the right and 0.125 in from the bottom.
    static func fourBySix(font: CardbackMessageFont, scale: CGFloat = 1) -> MessagePolygon {
        let w: CGFloat = 2700, h: CGFloat = 1800
        return threeZone(
            w: w, h: h,
            addressLeft: w * (1 - (3.2835 / 6.0 + 0.15 / 6.0)),
            addressTop: h * (1 - (2.375 / 4.0 + 0.125 / 4.0)),
            fontSize:   (font == .print ? 109 : 127) * scale,   // +30%
            lineHeight: (font == .print ? 125 : 133) * scale,   // Print 1.15x, Script 1.05x the font size
            jitter:     (font == .print ? 109 * 0.02 : 127 * 0.04) * scale,
            bandScale:  BrandingBandMetrics.fourBySixScale
        )
    }

    // MARK: 6x9

    // Native 6x9 back is 4050x2700 (9 x 6 in). LOB's address zone is 4 in wide and 2.375 in
    // tall, inset 0.15 in from the right and 0.125 in from the bottom.
    static let native6x9Size = CGSize(width: 4050, height: 2700)

    struct SixByNine {
        let polygon: MessagePolygon
        let bandOffsetX: CGFloat
        let bandOffsetY: CGFloat
    }

    static func sixByNine(font: CardbackMessageFont, size: CGSize, scale: CGFloat = 1) -> SixByNine {
        let w = size.width, h = size.height
        // Top-right corner, 1/4 in inside the trim at the top and the right.
        let bandOffsetX: CGFloat = w - BrandingBandMetrics.trimInset - BrandingBandMetrics.width
        let bandOffsetY: CGFloat = BrandingBandMetrics.trimInset
        let polygon = threeZone(
            w: w, h: h,
            addressLeft: w * (1 - (4.0 / 9.0 + 0.15 / 9.0)),
            addressTop: h * (1 - (2.375 / 6.0 + 0.125 / 6.0)),
            fontSize:   (font == .print ? 200 : 229) * scale,   // +30% (6x9 slider minimum = the original 154/176)
            lineHeight: (font == .print ? 230 : 240) * scale,   // Print 1.15x, Script 1.05x the font size
            jitter:     (font == .print ? 200 * 0.02 : 229 * 0.04) * scale
        )
        return SixByNine(polygon: polygon, bandOffsetX: bandOffsetX, bandOffsetY: bandOffsetY)
    }
}

enum MessageLayout {
    // Plain black: a clean, mechanical look (the old ballpoint-blue attempt, a muted navy
    // of 0.11/0.24/0.45, printed poorly).
    static let inkColor = UIColor.black

    struct Result {
        let frame: CTFrame
        // Whole message is visible inside the polygon.
        let fits: Bool
        // Height of the laid-out text block ÷ the polygon's full height,
        // 0...1 (a vertical-space measure, not a character-count one).
        let fill: CGFloat
    }

    // Start at a fixed position (line 2's slot, still inside the wide top
    // zone) so typing always begins in the same spot rather than jumping
    // around with message length. Only fall back to the full top-anchored
    // area when the message wouldn't otherwise fit. No indent on any line
    // (startIndent is 0; it applies to the first line of every paragraph).
    // How far each line is moved sideways, as a share of the polygon's lineJitter (-1...1),
    // by the line's slot counted down from the top of the polygon. A fixed pattern, so the
    // editor and the print match and the lines don't change as you type.
    static let jitterPattern: [CGFloat] = [0, 0.6, -0.5, 1.0, -0.8, 0.3, -1.0, 0.7, -0.3, 0.9, -0.6, 0.2]

    /// Draws a laid-out frame line by line, each with its own small sideways shift. The
    /// context must already be flipped the way CTFrameDraw expects.
    static func draw(_ frame: CTFrame, in ctx: CGContext, polygon: MessagePolygon) {
        let lines = CTFrameGetLines(frame) as? [CTLine] ?? []
        var origins = [CGPoint](repeating: .zero, count: lines.count)
        CTFrameGetLineOrigins(frame, CFRangeMake(0, 0), &origins)
        let box = CTFrameGetPath(frame).boundingBoxOfPath
        for (i, line) in lines.enumerated() {
            let base = CGPoint(x: box.origin.x + origins[i].x, y: box.origin.y + origins[i].y)
            let baselineFromTop = polygon.maxY - base.y
            let slot = max(0, Int(ceil((baselineFromTop - polygon.topY) / polygon.lineHeight)) - 1)
            let dx = polygon.lineJitter * jitterPattern[slot % jitterPattern.count]
            ctx.textPosition = CGPoint(x: base.x + dx, y: base.y)
            CTLineDraw(line, ctx)
        }
    }

    // Extra vertical space after each paragraph (hard line break): a quarter line.
    static func paragraphGap(_ polygon: MessagePolygon) -> CGFloat { 0.25 * polygon.lineHeight }

    static func layout(text: String, polygon: MessagePolygon, fontStyle: CardbackMessageFont) -> Result {
        let font = UIFont(name: fontStyle.uiFontName, size: polygon.fontSize)
            ?? UIFont.systemFont(ofSize: polygon.fontSize)
        let length = (text as NSString).length

        func makeFrame(startTopY: CGFloat, indent: CGFloat) -> (CTFrame, Int) {
            let style = NSMutableParagraphStyle()
            style.minimumLineHeight = polygon.lineHeight
            style.maximumLineHeight = polygon.lineHeight
            style.firstLineHeadIndent = indent
            // A little extra room under a line that ends with a hard break.
            style.paragraphSpacing = paragraphGap(polygon)
            let attr = NSAttributedString(
                string: text,
                attributes: [
                    .font: font,
                    .foregroundColor: inkColor,
                    .paragraphStyle: style
                ]
            )
            let framesetter = CTFramesetterCreateWithAttributedString(attr)
            let frame = CTFramesetterCreateFrame(framesetter, CFRangeMake(0, 0), polygon.path(from: startTopY), nil)
            return (frame, CTFrameGetVisibleStringRange(frame).length)
        }

        let startY = polygon.topY + polygon.lineHeight
        let (startFrame, startVisible) = makeFrame(startTopY: startY, indent: polygon.startIndent)
        let frame: CTFrame
        let visible: Int
        if startVisible >= length {
            frame = startFrame
            visible = startVisible
        } else {
            (frame, visible) = makeFrame(startTopY: polygon.topY, indent: 0)
        }

        let fits = visible >= length
        // Only whole lines fit, so capacity is the whole-line count, not the
        // raw polygon height — otherwise a full card tops out below 100%.
        let rawHeight = (polygon.zones.last?.yEnd ?? polygon.maxY) - polygon.topY
        let fullHeight = floor(rawHeight / polygon.lineHeight) * polygon.lineHeight
        // Lines are fixed-height (min == max line height), so the block's
        // height is exactly lineCount × lineHeight.
        let lineCount = CFArrayGetCount(CTFrameGetLines(frame))
        // Plus the extra space under each paragraph break that's visible.
        let visibleText = (text as NSString).substring(to: min(visible, length))
        let breaks = visibleText.reduce(0) { $1 == "\n" ? $0 + 1 : $0 }
        let blockHeight = CGFloat(lineCount) * polygon.lineHeight + CGFloat(breaks) * paragraphGap(polygon)
        let fill: CGFloat = fullHeight > 0
            ? min(1, blockHeight / fullHeight)
            : 0
        return Result(frame: frame, fits: fits, fill: fill)
    }

    /// The message as it is laid out: trailing spaces and newlines removed, and leading
    /// spaces and tabs removed, but leading line breaks KEPT, so a hard line feed at the very
    /// top of the message pushes the text down. A message of only whitespace becomes empty.
    static func cleaned(_ message: String) -> String {
        var rest = Substring(message)
        while let last = rest.last, last.isWhitespace { rest.removeLast() }
        let lead = rest.prefix(while: { $0.isWhitespace })
        let breaks = String(lead.filter { $0.isNewline })
        return breaks + rest.dropFirst(lead.count)
    }

    // Measures a message against BOTH card sizes for one font: it must fit
    // in each, and the fuller of the two sets the displayed percentage.
    static func measure(_ message: String, font: CardbackMessageFont, scale: CGFloat = 1) -> (fits: Bool, fill: CGFloat) {
        let text = cleaned(message)
        guard !text.isEmpty else { return (true, 0) }
        let a = layout(text: text, polygon: .fourBySix(font: font, scale: scale), fontStyle: font)
        let b = layout(text: text,
                       polygon: MessagePolygon.sixByNine(font: font, size: MessagePolygon.native6x9Size, scale: scale).polygon,
                       fontStyle: font)
        return (a.fits && b.fits, max(a.fill, b.fill))
    }
}

// The branding band: no background. Stack, all left aligned on one edge: brand-blue wordmark,
// the QR (black), the brand-blue tagline under the QR, then "Scan to Reply" in black.
// Sizes are in card-back pixels (450 dpi). The band is as tall as its content needs; the
// canvases and the 6x9 message polygon read the size from here.
enum BrandingBandMetrics {
    // 0.54 = 60% of the old band's scale (wordmark and tagline keep their relative sizes).
    static let textScale: CGFloat = 0.54
    static let wordmarkSize: CGFloat = 132 * textScale
    static let dropOffset: CGFloat = 30 * textScale
    static let taglineSize: CGFloat = 88 * textScale
    // The QR is as wide as the wordmark (the wordmark's width less its 4 px of slack).
    static var qrSize: CGFloat { wordmarkWidth - 4 }
    static let scanSize: CGFloat = 40
    /// Distance from the trim edge to the band's top and right sides: 1/4 in at 450 dpi.
    /// (The back is drawn at trim size; the 1/8 in print bleed is added around it afterwards,
    /// so this is 3/8 in from the edge of the finished file.)
    static let trimInset: CGFloat = 0.25 * 450
    /// The whole badge is drawn at this share of its size on the 4x6 (the 6x9 uses it at full size); 0.7 = 70%.
    static let fourBySixScale: CGFloat = 0.7
    static let gapToQR: CGFloat = 9.6          // was 24, cut by 60%
    static let gapToTagline: CGFloat = 7.2     // was 18, cut by 60%
    static let gapToScan: CGFloat = 6

    static var wordmarkFont: UIFont {
        UIFont(name: "Inter-ExtraBold", size: wordmarkSize) ?? UIFont.boldSystemFont(ofSize: wordmarkSize)
    }
    /// The wordmark's letters start this far below the top of its text line.
    static var capTopInset: CGFloat { wordmarkFont.ascender - wordmarkFont.capHeight }
    // "Card" and "Drop" are two separate Text views side by side, so measure them separately.
    static var wordmarkWidth: CGFloat {
        let attrs: [NSAttributedString.Key: Any] = [.font: wordmarkFont]
        return ceil(("Card" as NSString).size(withAttributes: attrs).width) + ceil(("Drop" as NSString).size(withAttributes: attrs).width) + 4
    }
    // The tagline's pieces use different fonts, so measure them as one attributed string.
    static var taglineWidth: CGFloat {
        let semi = UIFont.systemFont(ofSize: taglineSize, weight: .semibold)
        let bold = UIFont.systemFont(ofSize: taglineSize, weight: .bold)
        let inter = UIFont(name: "Inter-ExtraBold", size: taglineSize) ?? UIFont.boldSystemFont(ofSize: taglineSize)
        let s = NSMutableAttributedString()
        for (text, font) in [("On", bold), (".", semi), ("The", bold), (".", semi), ("FRIDGE", inter), (".", semi)] {
            s.append(NSAttributedString(string: text, attributes: [.font: font]))
        }
        return ceil(s.size().width) + 4
    }
    static var scanWidth: CGFloat {
        ceil(("Scan to Reply" as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: scanSize, weight: .regular)]).width) + 4
    }
    /// "Scan to Reply" runs top to bottom in a strip to the right of the QR.
    static let stripGap: CGFloat = 10
    static var stripWidth: CGFloat { UIFont.systemFont(ofSize: scanSize, weight: .regular).lineHeight.rounded(.up) }
    /// The QR and its label strip, together.
    static var qrGroupWidth: CGFloat { qrSize + stripGap + stripWidth }
    /// Everything shares one left edge: the wordmark, the QR (with its label to its right) and the tagline.
    static var width: CGFloat { max(wordmarkWidth, taglineWidth, qrGroupWidth) }
    static var coreWidth: CGFloat { width }
    /// Center of the strip, across (right of the QR).
    static var stripCenterX: CGFloat { qrX + qrSize + stripGap + stripWidth / 2 }

    // Vertical positions, from the top of the band (the wordmark's letters start at 0).
    // "Drop" sits dropOffset lower than "Card", so the wordmark ends that much lower.
    static var wordmarkBottom: CGFloat { -capTopInset + wordmarkFont.lineHeight + dropOffset }
    static var qrTop: CGFloat { wordmarkBottom + gapToQR }
    /// The QR + label group is left aligned with the wordmark and tagline.
    static var qrX: CGFloat { 0 }
    static var taglineTop: CGFloat { qrTop + qrSize + gapToTagline }
    static var taglineHeight: CGFloat {
        let inter = UIFont(name: "Inter-ExtraBold", size: taglineSize) ?? UIFont.boldSystemFont(ofSize: taglineSize)
        return max(UIFont.systemFont(ofSize: taglineSize, weight: .semibold).lineHeight, inter.lineHeight)
    }
    static var height: CGFloat { taglineTop + taglineHeight }
    static var size: CGSize { CGSize(width: width, height: height) }
}
