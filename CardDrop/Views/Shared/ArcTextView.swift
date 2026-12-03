import SwiftUI
import UIKit
import CoreText

// MARK: - Arc text layout (containerless captions)
//
// Lays the caption out glyph by glyph along circular arcs. Each wrapped line
// gets its own arc; all lines share ONE center (concentric, like text on a
// badge), so lines farther from the center sit on a larger circle and the
// inner lines bend slightly more. `arc` > 0 bows the text upward (rainbow),
// < 0 curves it downward (smile). Pure geometry — no drawing — so the editor,
// the print bake and the drag clamp all use the same numbers.

struct ArcGlyph {
    let character: String
    /// Bottom-center of the glyph's line box, in the layout's local space.
    let point: CGPoint
    /// Clockwise rotation (radians) applied about `point`.
    let angle: CGFloat
}

struct ArcLayout {
    let glyphs: [ArcGlyph]
    /// Bounding size of every glyph (plus the halo margin).
    let size: CGSize
    let font: UIFont
}

extension TextOverlay {
    // Bend of the widest line at |arc| = 100, in radians (~160°).
    private static let maxArcSweep: CGFloat = 2.8

    /// nil when the caption has a container, or has no text. With arc == 0 the
    /// lines are simply stacked straight and centered: drawn on a canvas with
    /// explicit margins, so slanted / script letters can't be cut off by the
    /// live renderer's text clipping.
    /// `scale` and `boxWidth` are the same already-scaled values
    /// TextOverlayBubbleView receives. `haloMargin` is extra room on every
    /// side so the halo isn't clipped by the Canvas.
    /// `inContainer`: lay out the text of a captioned container (bubble, box, pill, rectangle) with
    /// this same code, always flat and centered, so Lines, Spacing and wrapping behave exactly
    /// as they do without a container.
    func arcLayout(boxWidth: CGFloat, scale: CGFloat, haloMargin: CGFloat, inContainer: Bool = false) -> ArcLayout? {
        guard bgStyle == .none || inContainer else { return nil }
        let arc = bgStyle == .none ? self.arc : 0
        let alignment = (bgStyle == .none || bgStyle == .rectangle) ? self.alignment : CaptionAlignment.center

        let fontSize = min(self.fontSize, 120) * scale
        let font = UIFont(name: resolvedFontName, size: fontSize) ?? UIFont.systemFont(ofSize: fontSize)
        let lineHeight = ceil(font.lineHeight)
        // Lines are stacked one pitch apart (same share of the font size in every font), which is
        // tighter than a full line box; the box itself stays lineHeight tall.
        let pitch = linePitch(for: font)
        // Letter spacing: CoreText adds it after every character, including the last, so the
        // measured widths below take one spacing back off.
        let kern = effectiveSpacing * scale

        // 1. Wrap into lines (explicit line breaks first, then width wrap),
        //    measuring each line's width without trailing spaces.
        // `start`: UTF-16 index where the line begins in its paragraph (CTLine string
        // indexes are paragraph-relative, so wrapped lines need it).
        struct Line { let string: String; let ctLine: CTLine; let width: CGFloat; let start: Int }
        var lines: [Line] = []
        let source = text.isEmpty ? " " : text
        for paragraph in source.components(separatedBy: .newlines) {
            let attributed = NSAttributedString(string: paragraph, attributes: [.font: font, .kern: kern])
            let typesetter = CTTypesetterCreateWithAttributedString(attributed)
            let length = attributed.length
            if length == 0 {
                lines.append(Line(string: "", ctLine: CTLineCreateWithAttributedString(attributed), width: 0, start: 0))
                continue
            }
            var start = 0
            while start < length {
                var count = CTTypesetterSuggestLineBreak(typesetter, start, Double(boxWidth))
                if count <= 0 { count = 1 }
                let ctLine = CTTypesetterCreateLine(typesetter, CFRange(location: start, length: count))
                let width = CGFloat(CTLineGetTypographicBounds(ctLine, nil, nil, nil)
                                    - CTLineGetTrailingWhitespaceWidth(ctLine)) - kern
                let s = (paragraph as NSString).substring(with: NSRange(location: start, length: count))
                lines.append(Line(string: s, ctLine: ctLine, width: width, start: start))
                start += count
            }
        }
        guard let widest = lines.map(\.width).max(), widest > 0 else { return nil }

        // Straight (arc == 0): lines stacked one line height apart, each
        // centered on x = 0 (or justified left / right by `alignment`); no circle geometry.
        if arc == 0 {
            var glyphs: [ArcGlyph] = []
            var minX = CGFloat.greatestFiniteMagnitude, minY = CGFloat.greatestFiniteMagnitude
            var maxX = -CGFloat.greatestFiniteMagnitude, maxY = -CGFloat.greatestFiniteMagnitude
            for (i, line) in lines.enumerated() {
                guard line.width > 0 else { continue }
                let baseY = lineHeight + CGFloat(i) * pitch          // line box bottom
                // Justification: shorter lines sit against the left or right edge of the widest
                // line (center = no shift). Only visible when the caption has more than one line.
                let spare = widest - line.width
                let shift: CGFloat = alignment == .left ? -spare / 2 : (alignment == .right ? spare / 2 : 0)
                var utf16Index = line.start
                let chars = Array(line.string)
                for (k, ch) in chars.enumerated() {
                    let startOff = CGFloat(CTLineGetOffsetForStringIndex(line.ctLine, utf16Index, nil))
                    let nextIndex = utf16Index + String(ch).utf16.count
                    let endOff: CGFloat = (k == chars.count - 1)
                        ? CGFloat(CTLineGetTypographicBounds(line.ctLine, nil, nil, nil))
                        : CGFloat(CTLineGetOffsetForStringIndex(line.ctLine, nextIndex, nil))
                    utf16Index = nextIndex
                    if String(ch).trimmingCharacters(in: .whitespaces).isEmpty { continue }
                    let width = max(endOff - startOff - kern, 0)
                    let x = startOff + width / 2 - line.width / 2 + shift
                    glyphs.append(ArcGlyph(character: String(ch), point: CGPoint(x: x, y: baseY), angle: 0))
                    minX = min(minX, x - width / 2); maxX = max(maxX, x + width / 2)
                    minY = min(minY, baseY - lineHeight); maxY = max(maxY, baseY)
                }
            }
            guard !glyphs.isEmpty else { return nil }
            let dx = -minX + haloMargin, dy = -minY + haloMargin
            return ArcLayout(
                glyphs: glyphs.map { ArcGlyph(character: $0.character,
                                              point: CGPoint(x: $0.point.x + dx, y: $0.point.y + dy),
                                              angle: 0) },
                size: CGSize(width: ceil(maxX - minX + 2 * haloMargin),
                             height: ceil(maxY - minY + 2 * haloMargin)),
                font: font)
        }

        // 2. Circle geometry. sigma = +1 bows up, -1 curves down.
        let sigma: CGFloat = arc > 0 ? 1 : -1
        var sweep = max(abs(CGFloat(arc)) / 100 * Self.maxArcSweep, 0.02)

        // Letters are spaced along the circle through the MIDDLE of their
        // height, not the bottom of the line box. Spacing at the bottom made
        // letters fan apart when bowing up (tops on a bigger circle) and
        // crowd together when curving down (tops on a smaller one).
        let midOffset = -font.descender + font.capHeight / 2

        // EQUAL BEND: every line spans the same angle, so a short line tilts
        // as much at its ends as a long one (its circle is just smaller). The
        // lines therefore are not concentric: each has its own center,
        // placed so the lines stay one line height apart at the middle. At
        // the ends the gap changes (the longer line drops further), so the
        // bend is eased until the gap between neighbours stays above
        // `minGapFraction` of a line height.
        let minGapFraction: CGFloat = 0.5
        var worstDelta: CGFloat = 0           // largest width difference that closes the gap
        for i in 0..<max(lines.count - 1, 0) {
            let delta = sigma * (lines[i].width - lines[i + 1].width)
            if delta > worstDelta { worstDelta = delta }
        }
        if worstDelta > 0 {
            let allowed = (1 - minGapFraction) * pitch
            var guardCount = 0
            while guardCount < 200 {
                let closing = worstDelta / sweep * (1 - cos(sweep / 2))
                if closing <= allowed || sweep <= 0.02 { break }
                sweep *= 0.97
                guardCount += 1
            }
        }

        // Circle through the glyph mid-height for each line, and the radius
        // of its line-box bottom (where the glyphs stand).
        func midRadius(_ width: CGFloat) -> CGFloat { max(width / sweep, lineHeight) }
        let firstIndex = lines.firstIndex(where: { $0.width > 0 }) ?? 0
        let firstRadius = midRadius(lines[firstIndex].width) - sigma * midOffset
        let baselineY0 = -sigma * firstRadius       // first line's bottom, at its middle

        var glyphs: [ArcGlyph] = []
        var minX = CGFloat.greatestFiniteMagnitude, minY = CGFloat.greatestFiniteMagnitude
        var maxX = -CGFloat.greatestFiniteMagnitude, maxY = -CGFloat.greatestFiniteMagnitude

        for (i, line) in lines.enumerated() {
            guard line.width > 0 else { continue }
            let rMid = midRadius(line.width)
            let radius = rMid - sigma * midOffset
            // Center chosen so this line's bottom, at its middle, sits i
            // line heights below line 0's.
            let centerY = baselineY0 + CGFloat(i - firstIndex) * pitch + sigma * radius

            // Per-character offsets along the line (kerning included).
            var offsets: [(String, CGFloat, CGFloat)] = []   // (char, start, width)
            var utf16Index = line.start
            let chars = Array(line.string)
            for (k, ch) in chars.enumerated() {
                let startOff = CGFloat(CTLineGetOffsetForStringIndex(line.ctLine, utf16Index, nil))
                let nextIndex = utf16Index + String(ch).utf16.count
                let endOff: CGFloat = (k == chars.count - 1)
                    ? CGFloat(CTLineGetTypographicBounds(line.ctLine, nil, nil, nil))
                    : CGFloat(CTLineGetOffsetForStringIndex(line.ctLine, nextIndex, nil))
                offsets.append((String(ch), startOff, max(endOff - startOff - kern, 0)))
                utf16Index = nextIndex
            }

            for (ch, startOff, width) in offsets {
                if ch.trimmingCharacters(in: .whitespaces).isEmpty { continue }
                let mid = startOff + width / 2 - line.width / 2
                let phi = mid / rMid
                let point = CGPoint(x: radius * sin(phi), y: centerY - sigma * radius * cos(phi))
                let angle = sigma * phi
                glyphs.append(ArcGlyph(character: ch, point: point, angle: angle))

                // Corners of the glyph's line box, for the bounds.
                let n = CGPoint(x: sin(phi), y: -sigma * cos(phi))          // outward
                let up = CGPoint(x: sigma * n.x, y: sigma * n.y)
                let t = CGPoint(x: cos(phi), y: sigma * sin(phi))           // rightward
                for sx in [-0.5, 0.5] as [CGFloat] {
                    for h in [0, lineHeight] as [CGFloat] {
                        let cx = point.x + t.x * width * sx + up.x * h
                        let cy = point.y + t.y * width * sx + up.y * h
                        minX = min(minX, cx); maxX = max(maxX, cx)
                        minY = min(minY, cy); maxY = max(maxY, cy)
                    }
                }
            }
        }
        guard !glyphs.isEmpty else { return nil }

        // 3. Shift so the bounds (plus the halo margin) start at (0, 0).
        let dx = -minX + haloMargin
        let dy = -minY + haloMargin
        let shifted = glyphs.map {
            ArcGlyph(character: $0.character,
                     point: CGPoint(x: $0.point.x + dx, y: $0.point.y + dy),
                     angle: $0.angle)
        }
        return ArcLayout(
            glyphs: shifted,
            size: CGSize(width: ceil(maxX - minX + 2 * haloMargin),
                         height: ceil(maxY - minY + 2 * haloMargin)),
            font: font
        )
    }

    // Halo thickness multiplier (relative to font size) — shared by the
    // straight and the arced caption so the two always match.
    static let haloThickness: CGFloat = 1.0   // was 1.25; now 0.8 of that

    /// Halo offset unit at a given scale (see TextOverlayBubbleView).
    func haloUnit(scale: CGFloat) -> CGFloat {
        min(fontSize, 120) * scale / 22 * Self.haloThickness
    }

    /// Extra room on each side of a containerless caption so slanted / script
    /// display fonts (Bangers, Caveat...), whose letters reach past their
    /// advance width, aren't clipped at the edge of the caption's image.
    func glyphOverhang(scale: CGFloat) -> CGFloat {
        min(fontSize, 120) * scale * 0.2
    }

    /// Room the halo needs on each side of an arced caption.
    func arcHaloMargin(scale: CGFloat) -> CGFloat {
        ((haloEnabled && bgStyle == .none) ? haloUnit(scale: scale) * 0.9 : 0) + 2 * scale + glyphOverhang(scale: scale)
    }
}

// Offsets (in halo units) of the ring of text copies that make the halo:
// 16 on the outer ring set the thickness, 8 on the inner ring fill counters.
let haloRingOffsets: [(CGFloat, CGFloat)] = {
    var out: [(CGFloat, CGFloat)] = []
    for i in 0..<16 {
        let a = CGFloat(i) * 2 * .pi / 16
        out.append((cos(a) * 0.85, sin(a) * 0.85))
    }
    for i in 0..<8 {
        let a = (CGFloat(i) + 0.5) * 2 * .pi / 8
        out.append((cos(a) * 0.4, sin(a) * 0.4))
    }
    return out
}()

// MARK: - Drawing

struct ArcTextView: View {
    let overlay: TextOverlay
    let layout: ArcLayout
    let scale: CGFloat

    static func isEmoji(_ s: String) -> Bool {
        s.unicodeScalars.contains { $0.properties.isEmojiPresentation || $0.value == 0xFE0F }
    }

    var body: some View {
        let font = Font(layout.font)
        let halo = overlay.haloEnabled && overlay.bgStyle == .none   // never in a container
        let haloColor = overlay.haloColor
        let haloWhite = overlay.haloIsWhite
        let textColor = overlay.textColor
        let unit = overlay.haloUnit(scale: scale)

        Canvas { context, _ in
            // Halo first, for every glyph, so it never sits over a neighbor's letter.
            if halo {
                // Plain text halos are drawn straight in the halo color with no
                // filter (a brightness/tint filter gave the wrong color on the
                // black halo). Only color emoji, which ignore the halo color, go
                // through a layer that flattens them to a white or black silhouette.
                func drawRing(_ ctx: GraphicsContext, _ glyph: ArcGlyph) {
                    let resolved = ctx.resolve(
                        Text(glyph.character).font(font).foregroundColor(haloColor))
                    for o in haloRingOffsets {
                        var c = ctx
                        c.translateBy(x: glyph.point.x + o.0 * unit, y: glyph.point.y + o.1 * unit)
                        c.rotate(by: .radians(Double(glyph.angle)))
                        c.draw(resolved, at: .zero, anchor: .bottom)
                    }
                }
                for glyph in layout.glyphs where !Self.isEmoji(glyph.character) {
                    drawRing(context, glyph)
                }
                let emoji = layout.glyphs.filter { Self.isEmoji($0.character) }
                if !emoji.isEmpty {
                    context.drawLayer { layer in
                        if haloWhite {
                            layer.addFilter(.brightness(1))
                        } else {
                            // One filter (no ordering to get wrong): zero the
                            // color channels, keep alpha -> black silhouette.
                            var m = ColorMatrix()
                            m.r1 = 0; m.g2 = 0; m.b3 = 0
                            layer.addFilter(.colorMatrix(m))
                        }
                        for glyph in emoji { drawRing(layer, glyph) }
                    }
                }
            }
            for glyph in layout.glyphs {
                let resolved = context.resolve(
                    Text(glyph.character).font(font).foregroundColor(textColor))
                var c = context
                c.translateBy(x: glyph.point.x, y: glyph.point.y)
                c.rotate(by: .radians(Double(glyph.angle)))
                c.draw(resolved, at: .zero, anchor: .bottom)
            }
        }
        .frame(width: layout.size.width, height: layout.size.height)
    }
}
