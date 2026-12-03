import SwiftUI

// MARK: - Extruded Big Word Text  (Core Text — crisp vector fill/stroke per
// layer, not stacked SwiftUI Text copies, which blur/mush at the pixel
// offsets a real extrusion depth needs.)

private struct ExtrudedBigWordText: View {
    let text: String
    let fontName: String
    let fontSize: CGFloat
    let baseColor: Color
    let shadeColor: Color
    let outlineColor: Color
    var halftoneFill: Bool = false
    var fillStripes: [Color]? = nil
    var stripesVertical: Bool = false
    var gradientStripes: Bool = false

    // A true extruded 3D block, not a flat silhouette with a shadow behind
    // it: many solid-color (shadeColor, no gradient) copies packed at a
    // sub-pixel step so the "side" of the block reads as one continuous
    // surface instead of a few discrete, gapped shadow ghosts.
    private var depthReachX: CGFloat { fontSize * 0.05 }
    private var depthReachY: CGFloat { fontSize * 0.15 }
    private var depthStepSize: CGFloat { 0.75 }   // small, fixed — not font-size-proportional, so it stays sub-pixel-dense at any size
    private var depthSteps: Int { max(1, Int((max(depthReachX, depthReachY) / depthStepSize).rounded(.up))) }

    private var normalFont: UIFont {
        UIFont(name: fontName, size: fontSize) ?? UIFont.boldSystemFont(ofSize: fontSize)
    }
    private var outlineWidth: CGFloat { max(0.825, fontSize * 0.0198) }
    // Thin outer ring around the white outline — 1/3 the white border's own
    // visible thickness (which is outlineWidth, since the white stroke's
    // line width straddles the glyph edge and only its outer half shows).
    private var outerBorderWidth: CGFloat { outlineWidth * 4 / 3 }  // doubled from 2/3
    private var outerBorderColor: CGColor { UIColor(GreetingsCustomColorRules.shadowForOthers).cgColor }
    // The drop's own edge: white around the charcoal drop, otherwise the same
    // charcoal as the outer ring.
    private var dropEdgeColor: CGColor {
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
        UIColor(shadeColor).getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        UIColor(GreetingsCustomColorRules.shadowForOthers).getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        let isCharcoalDrop = a1 > 0 && abs(r1 - r2) < 0.01 && abs(g1 - g2) < 0.01 && abs(b1 - b2) < 0.01
        return isCharcoalDrop ? UIColor.white.cgColor : outerBorderColor
    }

    // First letter of each word is rendered 10% larger, with its baseline
    // counter-shifted by half the capHeight difference so it lands centered
    // against the rest of the word instead of just towering above the line.
    private var styledAttributedString: NSAttributedString {
        let bigFont = UIFont(name: fontName, size: fontSize * 1.1) ?? UIFont.boldSystemFont(ofSize: fontSize * 1.1)
        let baselineShift = -(bigFont.capHeight - normalFont.capHeight) / 2

        let result = NSMutableAttributedString(string: text)
        let fullRange = NSRange(location: 0, length: (text as NSString).length)
        result.addAttribute(.font, value: normalFont, range: fullRange)

        var atWordStart = true
        var utf16Offset = 0
        for ch in text {
            let len = String(ch).utf16.count
            if ch.isWhitespace {
                atWordStart = true
            } else if atWordStart {
                let range = NSRange(location: utf16Offset, length: len)
                result.addAttribute(.font, value: bigFont, range: range)
                result.addAttribute(.baselineOffset, value: baselineShift, range: range)
                atWordStart = false
            }
            utf16Offset += len
        }
        return result
    }

    // "Sitting on a big circle" bow, spanning true clock-face angles from
    // 9:00 (left edge) to 1:30 (right edge) — 0° is the circle's own top
    // (true "12:00"), positive = clockwise, so 9:00 = -90° and 1:30 = +45°.
    // This span is NOT symmetric about 0°, so the peak (closest approach to
    // the circle's actual top) lands slightly right of center, and the
    // right end sits a bit higher than the left end — that asymmetry is the
    // real geometry of a 9:00-to-1:30 arc, not a bug.
    private var arcHeight: CGFloat { fontSize * 0.40 }
    private var arcStartAngleDeg: CGFloat { -90 }  // 9:00
    private var arcEndAngleDeg: CGFloat { 45 }     // 1:30

    // MARK: - Per-glyph layout (arced)

    private struct ArcGlyph {
        let ctFont: CTFont
        let glyph: CGGlyph
        let baseX: CGFloat
        let baseY: CGFloat   // already includes the big-letter baselineOffset shift
        let centerX: CGFloat
    }

    // Drawing glyph-by-glyph (rather than CTFrameDraw's single straight line)
    // is what makes the arc possible — each glyph gets its own vertical lift
    // based on its horizontal position, while reusing Core Text's own glyph
    // positions so the baseline-shifted big first letters stay correct.
    private func layoutArcGlyphs() -> (glyphs: [ArcGlyph], lineWidth: CGFloat, ascent: CGFloat, descent: CGFloat) {
        let ctLine = CTLineCreateWithAttributedString(styledAttributedString)
        var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
        let lineWidth = CGFloat(CTLineGetTypographicBounds(ctLine, &ascent, &descent, &leading))

        guard let runs = CTLineGetGlyphRuns(ctLine) as? [CTRun] else {
            return ([], lineWidth, ascent, descent)
        }

        var result: [ArcGlyph] = []
        for run in runs {
            let count = CTRunGetGlyphCount(run)
            guard count > 0 else { continue }
            var glyphs = [CGGlyph](repeating: 0, count: count)
            CTRunGetGlyphs(run, CFRangeMake(0, count), &glyphs)
            var positions = [CGPoint](repeating: .zero, count: count)
            CTRunGetPositions(run, CFRangeMake(0, count), &positions)
            var advances = [CGSize](repeating: .zero, count: count)
            CTRunGetAdvances(run, CFRangeMake(0, count), &advances)

            let attrs = CTRunGetAttributes(run) as? [String: Any]
            let runFont = (attrs?[NSAttributedString.Key.font.rawValue] as? UIFont) ?? normalFont
            let ctFont = CTFontCreateWithFontDescriptor(runFont.fontDescriptor as CTFontDescriptor, runFont.pointSize, nil)

            for i in 0..<count {
                result.append(ArcGlyph(
                    ctFont: ctFont,
                    glyph: glyphs[i],
                    baseX: positions[i].x,
                    baseY: positions[i].y,
                    centerX: positions[i].x + advances[i].width / 2
                ))
            }
        }
        return (result, lineWidth, ascent, descent)
    }

    var body: some View {
        let (arcGlyphs, lineWidth, ascent, descent) = layoutArcGlyphs()
        let halfWidth = max(lineWidth / 2, 1)
        let pad = max(depthReachX, depthReachY) + outlineWidth + outerBorderWidth + 4

        // cos(theta) is proportional to height above the circle's own
        // center; normalized here against the LOWER of the two endpoints
        // (10:00, being farther from the true top, is always the lower one)
        // so that end sits at lift=0 and the peak (nearest true "12:00")
        // reaches the full arcHeight — the other end lands wherever its own
        // angle's cosine puts it, which is above 0 since 1:00 is closer to
        // the top than 10:00 is.
        let cosStart = cos(arcStartAngleDeg * .pi / 180)
        let cosEnd = cos(arcEndAngleDeg * .pi / 180)
        let minCos = min(cosStart, cosEnd)
        let cosRange = max(1 - minCos, 0.0001)
        let lift: (ArcGlyph) -> CGFloat = { g in
            let normalizedX = max(-1, min(1, (g.centerX - halfWidth) / halfWidth))
            let angleDeg = arcStartAngleDeg + (arcEndAngleDeg - arcStartAngleDeg) * (normalizedX + 1) / 2
            let cosTheta = cos(angleDeg * .pi / 180)
            return arcHeight * (cosTheta - minCos) / cosRange
        }

        // Reserve headroom for the actual highest-lifted glyph in THIS word,
        // not the flat arcHeight constant — a word whose peak-nearest letter
        // doesn't land exactly at the arc's true top (angle 0) reaches less
        // than the full arcHeight, and reserving the full amount regardless
        // left dead blank space above the letters that no padding cancelled.
        let maxLift = arcGlyphs.map(lift).max() ?? 0

        let canvasSize = CGSize(
            width: lineWidth + pad * 2,
            height: ascent + descent + maxLift + pad * 2
        )
        let originX = pad
        let originY = pad + descent

        let drawGlyphsIn: (CGContext) -> Void = { cg in
            for g in arcGlyphs {
                cg.saveGState()
                cg.translateBy(x: originX + g.baseX, y: originY + g.baseY + lift(g))
                var pos = CGPoint.zero
                CTFontDrawGlyphs(g.ctFont, [g.glyph], &pos, 1, cg)
                cg.restoreGState()
            }
        }

        // Real glyph outlines (not just drawn pixels) so a gradient fill can
        // be clipped exactly to the letterforms.
        let combinedGlyphPath: () -> CGPath = {
            let combined = CGMutablePath()
            for g in arcGlyphs {
                guard let glyphPath = CTFontCreatePathForGlyph(g.ctFont, g.glyph, nil) else { continue }
                var transform = CGAffineTransform(translationX: originX + g.baseX, y: originY + g.baseY + lift(g))
                if let transformed = glyphPath.copy(using: &transform) {
                    combined.addPath(transformed)
                }
            }
            return combined
        }

        return Canvas { context, size in
            context.withCGContext { cg in
                cg.textMatrix = .identity
                cg.translateBy(x: 0, y: size.height)
                cg.scaleBy(x: 1, y: -1)

                // Extruded block side — many tightly-packed, solid shadeColor
                // copies (no gradient) stepping from the farthest point back
                // to the front face, so the "side" reads as one continuous
                // 3D surface instead of a couple of gapped shadow ghosts.
                // Farthest layer also gets the outline, tracing the block's
                // back edge; the front face's own outline (below) traces the
                // front edge — together they bound the whole extruded shape.
                // Note: this translate happens after the context's y-flip
                // above, so a positive dy here would push the layer UP the
                // screen — negate it to get the intended down-right offset.
                // A clear shade (Drop: none) skips the whole extrusion, edge included.
                let hasDrop = UIColor(shadeColor).cgColor.alpha > 0
                for i in stride(from: depthSteps, through: hasDrop ? 1 : depthSteps + 1, by: -1) {
                    let t = CGFloat(i) / CGFloat(depthSteps)
                    cg.saveGState()
                    cg.translateBy(x: depthReachX * t, y: -depthReachY * t)
                    cg.setFillColor(UIColor(shadeColor).cgColor)
                    if i == depthSteps {
                        // Extrusion/"drop" edge — same darker-blue trace
                        // color as the front-facing letters' outer border,
                        // same width/pass as before (just a color swap).
                        cg.setLineWidth(outlineWidth * 2)
                        cg.setLineJoin(.round)
                        cg.setStrokeColor(dropEdgeColor)
                        cg.setTextDrawingMode(.fillStroke)
                    } else {
                        cg.setTextDrawingMode(.fill)
                    }
                    drawGlyphsIn(cg)
                    cg.restoreGState()
                }

                // Front face
                if halftoneFill {
                    // Vintage-print look: clip to the real glyph outlines and
                    // fill with a 45°-angled grid of dots (like an offset/
                    // litho halftone screen) instead of a solid color — the
                    // badge color shows through the gaps between dots.
                    let path = combinedGlyphPath()
                    // Typographic bounds (from CTLineGetTypographicBounds),
                    // not the raw glyph path's geometric bounding box — a
                    // decorative display font's paths can include swash/
                    // overshoot geometry taller than the letters' actual
                    // visual height.
                    let bounds = CGRect(x: originX, y: originY - descent, width: lineWidth, height: ascent + descent)

                    // Outer darker-blue border ring, drawn first (before the
                    // dot fill) so the fill's clipped interior repaint below
                    // covers the blue's inward-bleeding half, leaving only
                    // the outward half visible outside the letters.
                    cg.saveGState()
                    cg.addPath(path)
                    cg.setLineWidth(outlineWidth * 2 + outerBorderWidth * 2)
                    cg.setLineJoin(.round)
                    cg.setStrokeColor(outerBorderColor)
                    cg.strokePath()
                    cg.restoreGState()

                    cg.saveGState()
                    cg.addPath(path)
                    cg.clip()

                    let dotRadius = fontSize * 0.023
                    let dotSpacing = dotRadius * 1.4   // less than 2x radius so dots meaningfully overlap
                    cg.translateBy(x: bounds.midX, y: bounds.midY)
                    cg.rotate(by: 45 * .pi / 180)
                    cg.translateBy(x: -bounds.midX, y: -bounds.midY)
                    cg.setFillColor(UIColor(baseColor).cgColor)
                    let coverage = max(bounds.width, bounds.height) * 1.5
                    var y = bounds.midY - coverage
                    while y < bounds.midY + coverage {
                        var x = bounds.midX - coverage
                        while x < bounds.midX + coverage {
                            cg.fillEllipse(in: CGRect(x: x - dotRadius, y: y - dotRadius, width: dotRadius * 2, height: dotRadius * 2))
                            x += dotSpacing
                        }
                        y += dotSpacing
                    }
                    cg.restoreGState()

                    cg.saveGState()
                    cg.addPath(path)
                    cg.setLineWidth(outlineWidth * 2)
                    cg.setLineJoin(.round)
                    cg.setStrokeColor(UIColor(outlineColor).cgColor)
                    cg.strokePath()
                    cg.restoreGState()
                } else if let stripes = fillStripes, stripes.count >= 2 {
                    // Rainbow/striped look: clip to the real glyph outlines,
                    // then paint hard-edged bands (not a blended gradient —
                    // matches vintage postcard "GREETINGS FROM" lettering,
                    // which uses distinct color bands, not a smooth fade)
                    // across the full glyph extent, either stacked
                    // left-to-right or bottom-to-top.
                    let path = combinedGlyphPath()
                    // The real glyph ink's own bounding box (not the padded
                    // canvas or the typographic line box) — bands packed
                    // against this stay tight to the letters themselves, so
                    // all N colors read within a single letter's height
                    // instead of being mostly wasted on the surrounding
                    // extrusion/outline/arc padding.
                    let inkBounds = path.boundingBoxOfPath
                    let bandCount = CGFloat(stripes.count)

                    // Outer darker-blue border ring, drawn first (before the
                    // clipped stripe/gradient fill) so that fill's full
                    // interior repaint below covers the blue's inward-
                    // bleeding half, leaving only the outward half visible
                    // outside the letters.
                    cg.saveGState()
                    cg.addPath(path)
                    cg.setLineWidth(outlineWidth * 2 + outerBorderWidth * 2)
                    cg.setLineJoin(.round)
                    cg.setStrokeColor(outerBorderColor)
                    cg.strokePath()
                    cg.restoreGState()

                    cg.saveGState()
                    cg.addPath(path)
                    cg.clip()
                    if gradientStripes {
                        // Same color order/direction as the hard-band case.
                        // Vertical (scheme5) uses a short blend zone at each
                        // band boundary instead of one single stop per color
                        // — each color holds a flat plateau across most of
                        // its own band (blendFraction of the band width is
                        // spent fading into the next color), so the bands
                        // stay readably distinct instead of smearing into
                        // one continuous blur. Horizontal (scheme6) keeps
                        // the original fully-smooth single-stop-per-color
                        // blend — untouched.
                        let cgColors: CFArray
                        let locations: [CGFloat]
                        if stripesVertical {
                            let count = stripes.count
                            let blendFraction: CGFloat = 0.5
                            var cgColorsArr: [CGColor] = []
                            var locs: [CGFloat] = []
                            for (i, color) in stripes.enumerated() {
                                let bandStart = CGFloat(i) / CGFloat(count)
                                let bandEnd = CGFloat(i + 1) / CGFloat(count)
                                let bandWidth = bandEnd - bandStart
                                let inset = bandWidth * blendFraction / 2
                                let plateauStart = i == 0 ? bandStart : bandStart + inset
                                let plateauEnd = i == count - 1 ? bandEnd : bandEnd - inset
                                let cgColor = UIColor(color).cgColor
                                cgColorsArr.append(cgColor)
                                locs.append(plateauStart)
                                cgColorsArr.append(cgColor)
                                locs.append(plateauEnd)
                            }
                            cgColors = cgColorsArr as CFArray
                            locations = locs
                        } else {
                            cgColors = stripes.map { UIColor($0).cgColor } as CFArray
                            locations = (0..<stripes.count).map { CGFloat($0) / CGFloat(stripes.count - 1) }
                        }
                        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: cgColors, locations: locations) {
                            let startPoint: CGPoint
                            let endPoint: CGPoint
                            if stripesVertical {
                                // Red (first in the array) at the top, in
                                // this y-flipped (y-increases-upward) space.
                                startPoint = CGPoint(x: inkBounds.midX, y: inkBounds.maxY)
                                endPoint = CGPoint(x: inkBounds.midX, y: inkBounds.minY)
                            } else {
                                startPoint = CGPoint(x: inkBounds.minX, y: inkBounds.midY)
                                endPoint = CGPoint(x: inkBounds.maxX, y: inkBounds.midY)
                            }
                            cg.drawLinearGradient(gradient, start: startPoint, end: endPoint, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
                        }
                    } else {
                        for (i, color) in stripes.enumerated() {
                            let bandRect: CGRect
                            if stripesVertical {
                                // This context is y-flipped (see translateBy/
                                // scaleBy above) so y increases upward — index 0
                                // (red, first in the array) needs to land at the
                                // TOP band, so its y-slot is counted from the top
                                // down rather than from y=0 at the bottom.
                                let bandHeight = inkBounds.height / bandCount
                                let slotFromTop = bandCount - 1 - CGFloat(i)
                                bandRect = CGRect(x: inkBounds.minX, y: inkBounds.minY + bandHeight * slotFromTop,
                                                   width: inkBounds.width, height: bandHeight + 0.5)
                            } else {
                                let bandWidth = inkBounds.width / bandCount
                                bandRect = CGRect(x: inkBounds.minX + bandWidth * CGFloat(i), y: inkBounds.minY,
                                                   width: bandWidth + 0.5, height: inkBounds.height)
                            }
                            cg.setFillColor(UIColor(color).cgColor)
                            cg.fill(bandRect)
                        }
                    }
                    cg.restoreGState()

                    cg.saveGState()
                    cg.addPath(path)
                    cg.setLineWidth(outlineWidth * 2)
                    cg.setLineJoin(.round)
                    cg.setStrokeColor(UIColor(outlineColor).cgColor)
                    cg.strokePath()
                    cg.restoreGState()
                } else {
                    // Outer darker-blue border, stroke-only, drawn first so
                    // the white stroke drawn after it covers all but a thin
                    // outer ring.
                    cg.saveGState()
                    cg.setLineWidth(outlineWidth * 2 + outerBorderWidth * 2)
                    cg.setLineJoin(.round)
                    cg.setStrokeColor(outerBorderColor)
                    cg.setTextDrawingMode(.stroke)
                    drawGlyphsIn(cg)
                    cg.restoreGState()

                    // Flat fill — outline + fill in one crisp pass
                    cg.saveGState()
                    cg.setLineWidth(outlineWidth * 2)
                    cg.setLineJoin(.round)
                    cg.setStrokeColor(UIColor(outlineColor).cgColor)
                    cg.setFillColor(UIColor(baseColor).cgColor)
                    cg.setTextDrawingMode(.fillStroke)
                    drawGlyphsIn(cg)
                    cg.restoreGState()
                }
            }
        }
        .frame(width: canvasSize.width, height: canvasSize.height)
        .fixedSize()
    }
}

// MARK: - Greetings Caption View  (static — used in both editing canvas and PostcardFrontCanvas)

struct GreetingsCaptionView: View {
    let word: String
    // Raw, user-typed script line (GreetingsOverlay.scriptText) — the actual
    // rendered/measured string is GreetingsGeometry.displayScriptText(_:) of
    // this, which adds the nbsp lead-in and forces lowercase.
    let rawScriptText: String
    let preset: GreetingsPreset
    let bigWordFontSize: CGFloat   // fixed, absolute — no shrink-to-fit
    let scriptFontSize: CGFloat    // fixed, absolute — solved by the caller for a target "greetings from" width
    let isLandscape: Bool          // pull (script-to-bigword overlap) differs by orientation
    var printScale: CGFloat = 1.0  // canvas-units-per-print-pixel, so fixed-print-pixel values (e.g. the script/bigword gap) land the same visually in the small live-preview canvas and the full print-resolution canvas
    var backgroundOpacity: CGFloat = 1.0
    // Overrides preset.scriptColor when set — used so "greetings from"
    // reads in black against the harvest-gold badge background instead of
    // its usual yellow, which loses contrast there.
    var scriptColorOverride: Color? = nil
    // When false, skips drawing the background rectangle entirely (used by
    // GreetingsBadgeRenderer to cache just the letters/script as a
    // transparent-background bitmap — the background rectangle is then
    // drawn separately, live, so a background-opacity slider can respond
    // instantly without invalidating/re-rendering the cached bitmap).
    var drawsBackground: Bool = true
    // Extra horizontal padding added on TOP of badgeHPad, per side (print
    // scale) — the letters' own inset from the badge's edge (both .center
    // and .left/tilt now size themselves to their true content; Tilt's real
    // clearance from the CARD's edges comes from the rotated-bounding-box
    // math in GreetingsFixedPosition.center(...), not from this).
    var extraHorizontalPad: CGFloat = 0
    // Extra fixed leading padding, tilt (.left) only.
    var isTilt: Bool = false
    // Solid halo color drawn behind the script text (badge's own background
    // color choice) — fixed at 100% opacity always, independent of
    // backgroundOpacity, so the script stays legible even when the badge's
    // own background is faded out or set to .transparent.
    var scriptBorderColor: Color = .clear
    // Draw only one of the two elements (the other keeps its layout space but
    // is invisible) — used to render each element as its own bitmap so they
    // can be dragged independently, then composited back in the same z-order.
    var showScript: Bool = true
    var showBigWord: Bool = true

    var body: some View {
        let g = GreetingsGeometry(word: word, scriptText: rawScriptText, fontName: GreetingsGeometry.bigWordFontName, bigWordFontSize: bigWordFontSize, scriptFontSize: scriptFontSize, isLandscape: isLandscape, printScale: printScale)
        // Proportional to bigWordFontSize (not scriptFontSize, which never
        // changes) so the visual gap stays consistent regardless of word
        // length — previously a fixed scriptFontSize-based pull represented
        // an increasingly large fraction of the big word as long words
        // shrunk their own font, pulling the two closer together. Starting
        // ratios only — bigWordFontSize is typically several times
        // scriptFontSize, so these aren't the same numbers as before;
        // expect to need visual tuning.
        let bigWordPull = g.bigWordFontSize * (g.wordCount <= 5 ? 0.0 : 0.1)
        let scriptPull = g.bigWordFontSize * (isLandscape ? 0.2 : 0.2)
        let badgeHPad = g.bigWordFontSize * 0.06 + extraHorizontalPad * printScale
        let scriptText = g.scriptText

        // Top/bottom margins, fixed print-scale px, measured to the true
        // highest point of "greetings from" and the true lowest point of the
        // big word (extrusion drop included) — not to their layout frames.
        // Tilt gets a taller bottom margin than Center — must stay in sync
        // with GreetingsGeometry.estimatedBadgeSize()'s matching constants.
        let topMargin = (isTilt ? 70 : (isLandscape ? 90 : 80)) * printScale
        let bottomMargin = (isTilt ? -40 : -40) * printScale

        // Mirrors ExtrudedBigWordText's own internal `pad` (the blank margin
        // it reserves above/below the letters for the extrusion/outline),
        // so that margin can be cancelled out precisely on both top and
        // bottom below, in favor of the flat `margin` above/below.
        let bigWordOutlineWidth = max(0.825, g.bigWordFontSize * 0.0198)
        let bigWordDepthReachX = g.bigWordFontSize * 0.05
        let bigWordDepthReachY = g.bigWordFontSize * 0.15
        let bigWordPad = max(bigWordDepthReachX, bigWordDepthReachY) + bigWordOutlineWidth + bigWordOutlineWidth * 4 / 3 + 4

        // Pull the script line down toward the big word with a plain visual
        // offset rather than a cropped frame — offset never touches layout
        // size, so it can't accidentally collapse a sibling's space. The big
        // word stays centered (VStack's default alignment); only the script
        // line's position within its own width-matched box changes.
        VStack(alignment: .center, spacing: 0) {
            // Faux-bold: a real font weight can't go past DancingScript-Bold
            // (its heaviest named instance), so a few sub-pixel offset copies
            // thicken the strokes instead — same trick the hidden Burst
            // caption feature uses for its outline.
            ZStack {
                // Solid halo behind everything else — a ring of offset
                // duplicate copies (same principle as a drop shadow cast in
                // every direction, just with zero blur for a crisp, solid
                // edge instead of a soft one), colored with the badge's own
                // background color at a fixed 100% opacity regardless of
                // backgroundOpacity, so the script stays legible even when
                // the badge background is faded or .transparent.
                let borderThickness = g.scriptFontSize * 0.08 * 0.6   // 60% of the original thickness
                ForEach(Array(stride(from: 0.0, to: 360.0, by: 15.0)), id: \.self) { angle in
                    let rad = angle * .pi / 180
                    Text(scriptText)
                        .offset(x: cos(rad) * borderThickness, y: sin(rad) * borderThickness)
                        .foregroundColor(scriptBorderColor)
                }

                let boldOffset = g.scriptFontSize * 0.012
                ForEach([CGSize(width: -boldOffset, height: 0), CGSize(width: boldOffset, height: 0),
                         CGSize(width: 0, height: -boldOffset), CGSize(width: 0, height: boldOffset)], id: \.self) { o in
                    Text(scriptText).offset(o)
                }
                Text(scriptText)
            }
                .font(.custom(GreetingsGeometry.scriptFontName, size: g.scriptFontSize))
                .fontWeight(.heavy)
                .foregroundColor(scriptColorOverride ?? preset.scriptColor)
                .fixedSize()
                .frame(width: g.contentWidth, alignment: .leading)
                // Anchored to .leading (not the default .center) — the text
                // itself sits at the left edge of this contentWidth-wide
                // frame, so rotating around the frame's center would pivot
                // around a point far to the right of the actual glyphs,
                // wildly overstating how much the tilt lifts them.
                .rotationEffect(.degrees(-4), anchor: .leading)
                .offset(y: scriptPull)
                .padding(.bottom, -scriptPull)
                .padding(.top, topMargin)
                // Longer/smaller big words shrink their own font (to fit the
                // badge width cap) while scriptPull/bigWordPull stay fixed
                // pixel amounts — so the same overlap covers proportionally
                // more of a smaller big word. Rather than re-deriving the
                // pull as a function of word length, just guarantee the
                // script always paints on top when they do overlap.
                .opacity(showScript ? 1 : 0)
                .zIndex(1)

            ExtrudedBigWordText(
                text: g.displayWord,
                fontName: GreetingsGeometry.bigWordFontName,
                fontSize: g.bigWordFontSize,
                baseColor: preset.baseColor,
                shadeColor: preset.shadeColor,
                outlineColor: preset.outlineColor,
                halftoneFill: preset.halftoneFill,
                fillStripes: preset.fillStripes,
                stripesVertical: preset.stripesVertical,
                gradientStripes: preset.gradientStripes
            )
            // A blank Marquee draws nothing but still occupies the layout the
            // fallback word would, so the badge keeps its normal, stable size.
            .opacity((g.wordIsBlank || !showBigWord) ? 0 : 1)
            .padding(.top, 0)
            // Trims ExtrudedBigWordText's own internal bottom pad (bigWordPad,
            // computed above) — was previously a hardcoded -175/-155 that
            // didn't scale with bigWordFontSize, so it over-trimmed once a
            // long word shrunk the font (eating the bottom margin, leaving
            // the big word flush against the badge's bottom edge). Using
            // the actual computed pad value scales correctly at any length.
            .padding(.bottom, -bigWordPad)
            .offset(y: -bigWordPull)
            .padding(.top, -bigWordPull)
        }
        .padding(.horizontal, badgeHPad)
        .padding(.bottom, bottomMargin)
        .padding(.leading, isTilt ? 10 : 0)
        .background {
            if drawsBackground {
                Rectangle()
                    .fill(preset.badgeColor.opacity(backgroundOpacity))
            }
        }
        .fixedSize()
    }
}

// MARK: - Interactive Item View  (drag / resize / rotate handles)

private struct GreetingsBadgeRenderKey: Equatable {
    let word: String
    let scriptText: String
    let presetID: String
    // Hex of the picked color ("" unless the custom scheme is in use) so a new
    // color re-renders the cached bitmap.
    let customColorKey: String
    let customDropKey: String
    let fixedPosition: GreetingsFixedPosition
    let badgeColorChoice: GreetingsBadgeColor
    let scriptColorChoice: GreetingsScriptColor?
    let scriptCustomKey: String
    let haloEnabled: Bool
    let haloChoice: TextOverlay.HaloChoice
    let isLandscape: Bool
    let scriptSizePt: CGFloat?
    let bigWordHeightInches: CGFloat?
    let bannerIsLegacy: Bool
    let scriptOffset: CGSize
    let bigWordOffset: CGSize
}

struct GreetingsCaptionItemView: View {
    @Binding var overlay: GreetingsOverlay
    let canvasSize: CGSize
    var classicBorder: Bool = false    // Classic border: card-edge clearance is the shared safe-zone share of the photo (PostcardDraft.classicSafeZoneFraction)
    let isSelected: Bool
    var onMovingChanged: (Bool) -> Void = { _ in }
    let onSelect: () -> Void

    // The badge is rendered once as a bitmap at the canonical print
    // resolution (see GreetingsBadgeRenderer) and simply scaled down to fit
    // this canvas — never re-derived at this canvas's own small scale — so
    // the live editor and the print bake can never drift apart.
    @State private var renderedImage: UIImage?
    @State private var renderedSize: CGSize = .zero
    @State private var renderedKey: GreetingsBadgeRenderKey?

    // Dragging the words inside the banner. The two elements are rendered as
    // separate banner-size layers (GreetingsBadgeRenderer.renderLayers); while
    // a drag is live (and until the combined bitmap catches up afterwards)
    // those layers are shown, each shifted by its own live offset.
    private enum DragTarget { case script, group }
    @State private var liveGroup: CGSize?
    @State private var layers: GreetingsBadgeRenderer.Layers?
    @State private var dragTarget: DragTarget?
    @State private var dragStartOffset: CGSize = .zero
    @State private var liveOffsets: (script: CGSize, bigWord: CGSize)?

    private var isLandscape: Bool { canvasSize.width >= canvasSize.height }
    private var referenceWidth: CGFloat { isLandscape ? 2775 : 1875 }
    // Canonical-print-pixels-per-canvas-point — scales the print-resolution
    // bitmap (and its position) down to fit this (possibly tiny) canvas.
    private var displayScale: CGFloat { canvasSize.width / referenceWidth }

    private var currentKey: GreetingsBadgeRenderKey {
        GreetingsBadgeRenderKey(word: overlay.word, scriptText: overlay.scriptText, presetID: overlay.presetID, customColorKey: overlay.presetID == GreetingsPreset.customID ? overlay.customColor.hexKey : "", customDropKey: overlay.presetID == GreetingsPreset.customID ? (overlay.customDrop?.rawValue ?? "auto") : "", fixedPosition: overlay.fixedPosition, badgeColorChoice: overlay.badgeColorChoice, scriptColorChoice: overlay.scriptColorChoice, scriptCustomKey: overlay.scriptCustomColor?.hexKey ?? "", haloEnabled: overlay.haloEnabled, haloChoice: overlay.haloChoice, isLandscape: isLandscape, scriptSizePt: overlay.scriptSizePt, bigWordHeightInches: overlay.bigWordHeightInches, bannerIsLegacy: overlay.bannerIsLegacy, scriptOffset: overlay.scriptOffset, bigWordOffset: overlay.bigWordOffset)
    }

    private var usableLayers: GreetingsBadgeRenderer.Layers? {
        guard let l = layers, l.key == GreetingsBadgeRenderer.layersKey(overlay: overlay, isLandscape: isLandscape, classicBorder: classicBorder) else { return nil }
        return l
    }

    // Offsets in effect right now (print px), clamped to the banner.
    private func effectiveOffsets(_ l: GreetingsBadgeRenderer.Layers) -> (script: CGSize, bigWord: CGSize) {
        if let live = liveOffsets { return live }
        return (GreetingsBadgeRenderer.clamp(overlay.scriptOffset, bounds: l.scriptBounds, banner: l.size),
                GreetingsBadgeRenderer.clamp(overlay.bigWordOffset, bounds: l.bigWordBounds, banner: l.size))
    }

    // --- Geometry helpers (all in print-canvas px unless noted) ---
    private var canvasPx: CGSize { CGSize(width: referenceWidth, height: referenceWidth * canvasSize.height / canvasSize.width) }
    private var rotationRad: CGFloat { CGFloat(overlay.fixedPosition.rotationDegrees(isLandscape: isLandscape)) * .pi / 180 }
    private var baseCenter: CGPoint {
        let size = usableLayers?.size ?? (renderedKey == currentKey ? renderedSize : fallbackSize)
        return overlay.fixedPosition.center(badgeSize: size, canvasSize: canvasPx, classicBorder: classicBorder)
    }
    private var groupOffsetNow: CGSize { liveGroup ?? overlay.groupOffset }

    /// Banner-local px -> canvas points (rotate about the banner centre, then place).
    private func bannerToCanvas(_ banner: CGSize, center: CGPoint) -> CGAffineTransform {
        CGAffineTransform(translationX: -banner.width * displayScale / 2, y: -banner.height * displayScale / 2)
            .concatenating(CGAffineTransform(rotationAngle: rotationRad))
            .concatenating(CGAffineTransform(translationX: center.x * displayScale, y: center.y * displayScale))
    }

    /// Rotates a canvas-space vector into banner-local axes.
    private func toLocal(_ v: CGSize) -> CGSize {
        let c = cos(rotationRad), s = sin(rotationRad)
        return CGSize(width: v.width * c + v.height * s, height: -v.width * s + v.height * c)
    }

    // Touchable area (canvas points): just the two elements' own boxes (a
    // little padded), so touches elsewhere still reach the photo underneath.
    private func hitPath(_ l: GreetingsBadgeRenderer.Layers) -> Path {
        let off = effectiveOffsets(l)
        var path = Path()
        func add(_ b: CGRect?, _ o: CGSize, _ pad: CGFloat) {
            guard let b else { return }
            let r = b.offsetBy(dx: o.width, dy: o.height).insetBy(dx: -pad, dy: -pad)
            path.addRect(CGRect(x: r.minX * displayScale, y: r.minY * displayScale, width: r.width * displayScale, height: r.height * displayScale))
        }
        add(l.bigWordBounds, off.bigWord, 12)
        add(l.scriptBounds, off.script, 24)
        let center = CGPoint(x: baseCenter.x + groupOffsetNow.width, y: baseCenter.y + groupOffsetNow.height)
        return path.applying(bannerToCanvas(l.size, center: center))
    }

    /// Group offset limited so the words (both elements, tilt included) stay
    /// inside the safe zone (0.5in from the card edge).
    private func clampGroup(_ offset: CGSize, _ l: GreetingsBadgeRenderer.Layers, _ off: (script: CGSize, bigWord: CGSize)) -> CGSize {
        var union: CGRect?
        if let b = l.bigWordBounds { union = b.offsetBy(dx: off.bigWord.width, dy: off.bigWord.height) }
        if let b = l.scriptBounds {
            let r = b.offsetBy(dx: off.script.width, dy: off.script.height)
            union = union.map { $0.union(r) } ?? r
        }
        guard let u = union else { return .zero }
        let c = cos(rotationRad), s = sin(rotationRad)
        let base = baseCenter
        var minX = CGFloat.greatestFiniteMagnitude, maxX = -CGFloat.greatestFiniteMagnitude
        var minY = CGFloat.greatestFiniteMagnitude, maxY = -CGFloat.greatestFiniteMagnitude
        for p in [CGPoint(x: u.minX, y: u.minY), CGPoint(x: u.maxX, y: u.minY), CGPoint(x: u.minX, y: u.maxY), CGPoint(x: u.maxX, y: u.maxY)] {
            let dx = p.x - l.size.width / 2, dy = p.y - l.size.height / 2
            let x = base.x + dx * c - dy * s, y = base.y + dx * s + dy * c
            minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
        }
        let inset = GreetingsBadgeRenderer.edgeClearance(isLandscape: isLandscape, classicBorder: classicBorder)
        func limit(_ v: CGFloat, _ lo: CGFloat, _ hi: CGFloat) -> CGFloat { lo <= hi ? min(max(v, lo), hi) : 0 }
        return CGSize(width: limit(offset.width, inset - minX, canvasPx.width - inset - maxX),
                      height: limit(offset.height, inset - minY, canvasPx.height - inset - maxY))
    }

    /// Script offset limited to the banner AND the safe zone (0.5in from the
    /// card edge, tilt included): the banner is roomier than the safe zone.
    private func scriptClamped(_ moved: CGSize, _ l: GreetingsBadgeRenderer.Layers) -> CGSize {
        var o = GreetingsBadgeRenderer.clamp(moved, bounds: l.scriptBounds, banner: l.size)
        guard let b = l.scriptBounds else { return o }
        let c = cos(rotationRad), s = sin(rotationRad)
        let center = CGPoint(x: baseCenter.x + groupOffsetNow.width, y: baseCenter.y + groupOffsetNow.height)
        let inset = GreetingsBadgeRenderer.edgeClearance(isLandscape: isLandscape, classicBorder: classicBorder)
        for _ in 0..<4 {
            let r = b.offsetBy(dx: o.width, dy: o.height)
            var minX = CGFloat.greatestFiniteMagnitude, maxX = -CGFloat.greatestFiniteMagnitude
            var minY = CGFloat.greatestFiniteMagnitude, maxY = -CGFloat.greatestFiniteMagnitude
            for p in [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.maxX, y: r.maxY)] {
                let dx = p.x - l.size.width / 2, dy = p.y - l.size.height / 2
                let x = center.x + dx * c - dy * s, y = center.y + dx * s + dy * c
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
            }
            let cx = max(inset - minX, 0) - max(maxX - (canvasPx.width - inset), 0)
            let cy = max(inset - minY, 0) - max(maxY - (canvasPx.height - inset), 0)
            if abs(cx) < 0.5 && abs(cy) < 0.5 { break }
            let lc = toLocal(CGSize(width: cx, height: cy))
            o = GreetingsBadgeRenderer.clamp(CGSize(width: o.width + lc.width, height: o.height + lc.height), bounds: l.scriptBounds, banner: l.size)
        }
        return o
    }

    private func dragGesture() -> some Gesture {
        DragGesture(minimumDistance: 3)
            .onChanged { v in
                guard let l = usableLayers else { return }
                if dragTarget == nil {
                    // "greetings from" sits on top, so it wins where they overlap.
                    let off = effectiveOffsets(l)
                    let d = toLocal(CGSize(width: v.startLocation.x / displayScale - (baseCenter.x + groupOffsetNow.width),
                                           height: v.startLocation.y / displayScale - (baseCenter.y + groupOffsetNow.height)))
                    let p = CGPoint(x: d.width + l.size.width / 2, y: d.height + l.size.height / 2)
                    if let b = l.scriptBounds, b.offsetBy(dx: off.script.width, dy: off.script.height).insetBy(dx: -24, dy: -24).contains(p) {
                        dragTarget = .script; dragStartOffset = off.script
                        liveOffsets = off
                    } else if let b = l.bigWordBounds, b.offsetBy(dx: off.bigWord.width, dy: off.bigWord.height).insetBy(dx: -12, dy: -12).contains(p) {
                        // The big word carries the whole badge (the phrase keeps its place relative to it).
                        dragTarget = .group; dragStartOffset = overlay.groupOffset
                        liveGroup = overlay.groupOffset
                    } else {
                        return
                    }
                    onSelect()
                }
                let t = CGSize(width: v.translation.width / displayScale, height: v.translation.height / displayScale)
                switch dragTarget {
                case .script:
                    guard var live = liveOffsets else { return }
                    let lt = toLocal(t)
                    let moved = CGSize(width: dragStartOffset.width + lt.width, height: dragStartOffset.height + lt.height)
                    live.script = scriptClamped(moved, l)
                    liveOffsets = live
                case .group:
                    let moved = CGSize(width: dragStartOffset.width + t.width, height: dragStartOffset.height + t.height)
                    liveGroup = clampGroup(moved, l, effectiveOffsets(l))
                case nil: break
                }
            }
            .onEnded { _ in
                switch dragTarget {
                case .script:
                    if let live = liveOffsets { overlay.scriptOffset = live.script }
                case .group:
                    if let g = liveGroup { overlay.groupOffset = g }
                    liveGroup = nil
                case nil: break
                }
                dragTarget = nil
            }
    }

    // Only used as a placeholder to solve initial placement for the very
    // first frame, before the real bitmap (and its exact size) is ready.
    private var fallbackSize: CGSize {
        return overlay.estimatedBannerSize(isLandscape: isLandscape, classicBorder: classicBorder)
    }

    var body: some View {
        let printSize = renderedKey == currentKey ? renderedSize : fallbackSize
        // Badge now always sizes itself to its true rendered content — Tilt's
        // clearance from the card's left/right edges is guaranteed by the
        // rotated-bounding-box math in GreetingsFixedPosition.center(...),
        // not by artificially widening the badge itself.
        let baseC = overlay.fixedPosition.center(badgeSize: printSize, canvasSize: CGSize(width: referenceWidth, height: referenceWidth * canvasSize.height / canvasSize.width), classicBorder: classicBorder)
        let center = CGPoint(x: baseC.x + groupOffsetNow.width, y: baseC.y + groupOffsetNow.height)
        let rotationDeg = overlay.fixedPosition.rotationDegrees(isLandscape: isLandscape)

        let showLayers = liveOffsets != nil && usableLayers != nil
        let badgeLayer = Group {
            if showLayers || (renderedImage != nil && renderedKey == currentKey) {
                let shownSize = showLayers ? usableLayers!.size : renderedSize
                let w = shownSize.width * displayScale
                let h = shownSize.height * displayScale
                // No background is drawn (banners are always transparent): the
                // invisible banner just gives the words room to be arranged.
                ZStack {
                    Group {
                        if showLayers, let l = usableLayers {
                            let off = effectiveOffsets(l)
                            ZStack {
                                // Big word underneath, "greetings from" on top.
                                Image(uiImage: l.bigWord).resizable().frame(width: w, height: h)
                                    .offset(x: off.bigWord.width * displayScale, y: off.bigWord.height * displayScale)
                                Image(uiImage: l.script).resizable().frame(width: w, height: h)
                                    .offset(x: off.script.width * displayScale, y: off.script.height * displayScale)
                            }
                            .frame(width: w, height: h)
                        } else if let img = renderedImage {
                            Image(uiImage: img)
                                .resizable()
                                .frame(width: w, height: h)
                        }
                    }
                    .frame(width: w, height: h)
                }
                .frame(width: w, height: h)
            } else {
                Color.clear.frame(width: 1, height: 1)
            }
        }
        // Selection ring
        .overlay(
            RoundedRectangle(cornerRadius: 4)
                .stroke(isSelected ? Color.white : Color.clear, lineWidth: 1.5)
                .padding(-4)
        )
        .rotationEffect(Angle(degrees: rotationDeg))
        .position(x: center.x * displayScale, y: center.y * displayScale)
        .onTapGesture { onSelect() }
        .overlay(
            Color.clear
                .contentShape(usableLayers.map { hitPath($0) } ?? Path())
                .gesture(dragGesture(), including: (isSelected && usableLayers != nil) ? .all : .none)
                // Only grab touches while selected; otherwise a tap on the
                // badge must reach onTapGesture above to open its controls.
                .allowsHitTesting(isSelected && usableLayers != nil)
        )

        badgeLayer
        .onChange(of: dragTarget != nil) { _, moving in onMovingChanged(moving) }
        .task(id: currentKey) {
            guard let result = GreetingsBadgeRenderer.render(overlay: overlay, isLandscape: isLandscape, scale: GreetingsBadgeRenderer.editorScale, classicBorder: classicBorder) else { return }
            renderedImage = result.image
            renderedSize = result.size
            renderedKey = currentKey
            if dragTarget == nil { liveOffsets = nil }
        }
        .task(id: GreetingsBadgeRenderer.layersKey(overlay: overlay, isLandscape: isLandscape, classicBorder: classicBorder) + (isSelected ? "|sel" : "")) {
            // The per-element layers are only needed to drag, i.e. while this
            // banner is selected; wait a beat so slider/typing changes don't
            // re-render them on every tick.
            guard isSelected else { return }
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard !Task.isCancelled else { return }
            layers = GreetingsBadgeRenderer.renderLayers(overlay: overlay, isLandscape: isLandscape, scale: GreetingsBadgeRenderer.editorScale, classicBorder: classicBorder)
        }
        // When the editor closes (Save, Close, or tapping away): if the words were stretched
        // past the allowed area, move the badge back inside.
        .onChange(of: isSelected) { was, now in
            if was && !now { snapIntoSafeZone() }
        }
    }

    /// Moves the whole badge (groupOffset) back inside the safe zone (0.5in from the card edge)
    /// if the words now stick out of it. If the words are bigger than the zone on an axis,
    /// nothing can fit, so the badge goes back to its default spot on that axis.
    private func snapIntoSafeZone() {
        guard dragTarget == nil, let l = usableLayers else { return }
        let snapped = clampGroup(overlay.groupOffset, l, effectiveOffsets(l))
        if abs(snapped.width - overlay.groupOffset.width) > 0.5 || abs(snapped.height - overlay.groupOffset.height) > 0.5 {
            withAnimation(.easeOut(duration: 0.2)) { overlay.groupOffset = snapped }
        }
    }
}

// MARK: - Color Swatch  (shows a preset's 3-color scheme — fill / depth / script)

struct GreetingsColorSwatch: View {
    let preset: GreetingsPreset
    let isSelected: Bool

    var body: some View {
        ZStack {
            if let stripes = preset.fillStripes, stripes.count >= 2 {
                if preset.gradientStripes {
                    // Real gradient preview, same direction as the actual
                    // render, rather than hard-masked wedges.
                    Circle()
                        .fill(LinearGradient(
                            gradient: Gradient(colors: stripes),
                            startPoint: preset.stripesVertical ? .top : .leading,
                            endPoint: preset.stripesVertical ? .bottom : .trailing
                        ))
                        .frame(width: 26, height: 26)
                        .offset(x: -6, y: -4)
                } else {
                    // Thin wedges fanning out from center so the swatch reads
                    // as striped rather than a single blended color — banded
                    // the same direction as the actual render (vertical
                    // schemes get horizontal bands stacked top-to-bottom;
                    // horizontal schemes get vertical bands side-by-side).
                    let bandSize: CGFloat = 26 / CGFloat(stripes.count)
                    ForEach(Array(stripes.enumerated()), id: \.offset) { i, color in
                        let slot = CGFloat(i) - CGFloat(stripes.count - 1) / 2
                        Circle().fill(color)
                            .frame(width: 26, height: 26)
                            .mask(
                                Rectangle()
                                    .frame(width: preset.stripesVertical ? 26 : bandSize,
                                           height: preset.stripesVertical ? bandSize : 26)
                                    .offset(x: preset.stripesVertical ? 0 : slot * bandSize,
                                            y: preset.stripesVertical ? slot * bandSize : 0)
                            )
                    }
                    .offset(x: -6, y: -4)
                }
            } else {
                Circle().fill(preset.baseColor).frame(width: 26, height: 26)
                    .offset(x: -6, y: -4)
            }
            Circle().fill(preset.shadeColor).frame(width: 18, height: 18)
                .offset(x: 9, y: 6)
            Circle().fill(preset.scriptColor).frame(width: 12, height: 12)
                .offset(x: -10, y: 11)
        }
        .frame(width: 44, height: 44)
        .background(Color(.secondarySystemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 999))
        .overlay(
            RoundedRectangle(cornerRadius: 999)
                .stroke(isSelected ? Color.accentColor : Color.gray.opacity(0.25),
                        lineWidth: isSelected ? 2.5 : 1)
        )
    }
}

// MARK: - Edit Panel

struct GreetingsCaptionEditPanel: View {
    @Binding var overlay: GreetingsOverlay
    var classicBorder: Bool = false
    // Card orientation — needed to show an old banner's script size on its slider.
    var isLandscape: Bool = false
    // "Put subject in front" — whether a cutout already exists (button reads
    // as active/toggled-on) and whether one is currently being computed
    // (button shows a spinner and ignores taps meanwhile). The actual
    // segmentation work happens in the parent step view, not here.
    var isSubjectCutoutActive: Bool
    var isGeneratingSubjectCutout: Bool
    var onToggleSubjectCutout: () -> Void
    var onDelete: () -> Void
    var onDone: () -> Void

    @FocusState private var textFocused: Bool
    private let wordCharLimit = 20
    // Script line ("greetings from" by default) — a full phrase rather than
    // a single word, so it gets more room than wordCharLimit. Its rendered
    // WIDTH is always forced to a fixed target (GreetingsGeometry.
    // scriptFontSize solves font size against that target for whatever text
    // is present) rather than wrapping/overflowing, so this cap exists for
    // legibility (keeping the auto-shrunk font from getting too small), not
    // to prevent physical overflow.
    private let scriptCharLimit = 25

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {

            // Row 1: "Greetings" label + script text color swatches + Halo
            // toggle (halo's own color is fixed per swatch — see
            // GreetingsScriptColor.haloColor — this just turns it on/off).
            HStack(spacing: 8) {
                // Wider than a plain label, but no explicit frame — TextField
                // greedily fills whatever space is left after the swatches/
                // Halo pill take their fixed widths, same as any HStack with
                // one flexible + several fixed-size children.
                TextField("greetings from", text: $overlay.scriptText)
                    .textFieldStyle(.roundedBorder)
                    .font(.caption)
                    .onChange(of: overlay.scriptText) { _, new in
                        if new.count > scriptCharLimit { overlay.scriptText = String(new.prefix(scriptCharLimit)) }
                    }
                HStack(spacing: 6) {
                    ForEach(GreetingsScriptColor.allCases) { choice in
                        // Nothing is highlighted until the user explicitly
                        // taps a swatch — until then the scheme's own
                        // default color is in effect but unmarked here.
                        let isSelected = overlay.scriptCustomColor == nil && overlay.scriptColorChoice == choice
                        Circle()
                            .fill(choice.color)
                            .frame(width: 24, height: 24)
                            .overlay(
                                Circle()
                                    .stroke(Color.primary.opacity(isSelected ? 0.8 : 0.15),
                                            lineWidth: isSelected ? 2.5 : 1)
                            )
                            .onTapGesture { overlay.scriptColorChoice = choice; overlay.scriptCustomColor = nil }
                    }
                    SwatchColorPicker(selection: Binding(
                        get: { overlay.scriptCustomColor ?? overlay.scriptColorChoice?.color ?? .greetingsScriptYellow },
                        set: { overlay.scriptCustomColor = $0 }
                    ), supportsOpacity: false)
                    .frame(width: 24, height: 24)
                    .clipShape(Circle())
                    .overlay(Circle().stroke(Color.primary.opacity(overlay.scriptCustomColor != nil ? 0.8 : 0.15),
                                             lineWidth: overlay.scriptCustomColor != nil ? 2.5 : 1))
                    Button(action: { overlay.cycleHalo() }) {
                        HStack(spacing: 5) {
                            Text("Halo")
                            if overlay.haloEnabled {
                                Circle()
                                    .fill(overlay.scriptHaloColor)
                                    .frame(width: 10, height: 10)
                                    .overlay(Circle().stroke(Color.gray.opacity(0.7), lineWidth: 1))
                            }
                        }
                    }
                        .font(.system(size: 13, weight: .semibold))
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 16)
                        .frame(height: 30)
                        .background(overlay.haloEnabled ? Color.accentColor : Color(.secondarySystemBackground))
                        .foregroundColor(overlay.haloEnabled ? .white : .primary)
                        .cornerRadius(999)
                }
            }

            // Row 2: "From" label + word input
            HStack(spacing: 8) {
                Text("From").font(.caption).foregroundColor(.secondary)

                TextField("Mom, Missouri, Buddy…", text: $overlay.word)
                    .textFieldStyle(.roundedBorder)
                    .focused($textFocused)
                    .onChange(of: overlay.word) { _, new in
                        if new.count > wordCharLimit { overlay.word = String(new.prefix(wordCharLimit)) }
                    }
            }

            // Row 2: Color Options
            HStack(spacing: 8) {
                Text("Colors").font(.caption).foregroundColor(.secondary)
                ForEach(GreetingsPreset.all) { preset in
                    GreetingsColorSwatch(preset: preset, isSelected: preset.id == overlay.presetID)
                        .onTapGesture {
                            overlay.presetID = preset.id
                            // A new color scheme resets the script color back
                            // to the default yellow swatch (kept selected,
                            // not nil, so halo stays in effect).
                            overlay.scriptColorChoice = .yellow
                            overlay.scriptCustomColor = nil
                        }
                }
                // Any color: the big word takes it, with a deep shadow and an
                // outline chosen automatically (see GreetingsPreset.custom).
                SwatchColorPicker(selection: Binding(
                    get: { overlay.customColor },
                    set: { newColor in
                        overlay.customColor = newColor
                        overlay.customDrop = nil          // a new color re-picks the drop automatically
                        overlay.presetID = GreetingsPreset.customID
                        overlay.scriptColorChoice = .yellow
                        overlay.scriptCustomColor = nil
                    }
                ), supportsOpacity: false)
                .frame(width: 44, height: 44)
                .background(Color(.secondarySystemBackground))
                .clipShape(RoundedRectangle(cornerRadius: 999))
                .overlay(
                    RoundedRectangle(cornerRadius: 999)
                        .stroke(overlay.presetID == GreetingsPreset.customID ? Color.accentColor : Color.gray.opacity(0.25),
                                lineWidth: overlay.presetID == GreetingsPreset.customID ? 2.5 : 1)
                )

                // Drop: roundabout through the three drop shadows for a custom
                // color (charcoal, red, near-white); the dot shows the current
                // one (no dot and grey = no drop). Same pill as the caption Halo button. Starts on the
                // automatic pick.
                if overlay.presetID == GreetingsPreset.customID {
                    let current = overlay.customDrop ?? GreetingsPreset.automaticDrop(for: overlay.customColor)
                    Button(action: { overlay.customDrop = current.next }) {
                        HStack(spacing: 5) {
                            Text("3D")
                            if current != .none {
                                Circle()
                                    .fill(current.color)
                                    .frame(width: 10, height: 10)
                                    .overlay(Circle().stroke(Color.gray.opacity(0.7), lineWidth: 1))
                            }
                        }
                    }
                    .font(.system(size: 13, weight: .semibold))
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 16)
                    .frame(height: 30)
                    .background(current != .none ? Color.accentColor : Color(.secondarySystemBackground))
                    .foregroundColor(current != .none ? .white : .primary)
                    .cornerRadius(999)
                }
            }

            // Row 3: Position — one segmented control (Level / Tilt).
            HStack(spacing: 8) {
                CompactSegmentedControl(
                    options: GreetingsFixedPosition.allCases.map(\.displayName),
                    selection: Binding(
                        get: { overlay.fixedPosition.displayName },
                        set: { name in
                            if let pos = GreetingsFixedPosition.allCases.first(where: { $0.displayName == name }) {
                                overlay.fixedPosition = pos
                            }
                        }
                    )
                )
            }

            // Row 3b: "Put subject in front" — cuts the photo's main
            // subject out (on-device Vision segmentation) and inserts it as
            // a read-only layer directly above this banner, so the subject
            // appears to stand in front of it. Tapping again while active
            // removes that layer. Silent no-op if segmentation fails or
            // finds no subject — no error shown, per spec.
            HStack(spacing: 8) {
                Button(action: onToggleSubjectCutout) {
                    HStack(spacing: 6) {
                        if isGeneratingSubjectCutout {
                            ProgressView().scaleEffect(0.7)
                        } else {
                            Image(systemName: isSubjectCutoutActive ? "person.crop.rectangle.fill" : "person.crop.rectangle")
                        }
                        Text("Put subject in front")
                    }
                    .font(.system(size: 13, weight: .medium))
                    .padding(.horizontal, 12)
                    .frame(height: 30)
                }
                .background(isSubjectCutoutActive ? Color.accentColor : Color(.secondarySystemBackground))
                .foregroundColor(isSubjectCutoutActive ? .white : .primary)
                .cornerRadius(999)
                .disabled(isGeneratingSubjectCutout)
            }

            // Size row: "greetings from" intro (24-42 pt) and the big word's
            // letter height (0.5-3 in), independent of each other, on one
            // line. The banner never shrinks below its default size, so
            // smaller words just sit inside it.
            HStack(spacing: 8) {
                Text("Intro").font(.caption).foregroundColor(.secondary)
                Slider(
                    value: Binding(
                        get: { Double(overlay.scriptSliderPt(isLandscape: isLandscape, classicBorder: classicBorder)) },
                        set: { overlay.scriptSizePt = CGFloat($0) }
                    ),
                    in: Double(GreetingsSizing.scriptMinPt)...Double(GreetingsSizing.scriptMaxPt)
                )
                Text("Banner").font(.caption).foregroundColor(.secondary)
                Slider(
                    value: Binding(
                        get: { min(Double(overlay.bigWordSliderInches), Double(overlay.bigWordFitMaxInches(isLandscape: isLandscape, classicBorder: classicBorder))) },
                        set: { overlay.bigWordHeightInches = CGFloat($0) }
                    ),
                    in: Double(GreetingsSizing.bigMinInches)...max(Double(GreetingsSizing.bigMinInches), Double(overlay.bigWordFitMaxInches(isLandscape: isLandscape, classicBorder: classicBorder)))
                )
            }

            Button {
                overlay.scriptOffset = .zero
                overlay.bigWordOffset = .zero
                overlay.groupOffset = .zero
            } label: {
                Text("Reset positions")
                    .font(.system(size: 13, weight: .medium))
                    .padding(.horizontal, 12)
                    .frame(height: 30)
            }
            .background(Color(.secondarySystemBackground))
            .foregroundColor(.primary)
            .cornerRadius(999)
            .disabled(overlay.scriptOffset == .zero && overlay.bigWordOffset == .zero && overlay.groupOffset == .zero)

            // Row 5: Done / Delete — on their own line, below the rest of
            // the controls rather than crowding the word-input row.
            HStack(spacing: 8) {
                Button("Save", action: onDone)
                    .savePill()

                Button(action: onDelete) {
                    Image(systemName: "trash").foregroundColor(.red)
                }
                .frame(width: 36, height: 36)
                .contentShape(Rectangle())
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 10)
        .background(Color(.systemBackground))
    }
}
