import Foundation
import AppKit
import CoreGraphics
import CoreText

CTFontManagerRegisterFontsForURL(URL(fileURLWithPath: CommandLine.arguments[1]) as CFURL, .process, nil)
let fontSize: CGFloat = 1000
let font = CTFontCreateWithName("Inter-ExtraBold" as CFString, fontSize, nil)
let nsFont = unsafeBitCast(font, to: NSFont.self)
func wordPath(_ text: String, origin: CGPoint) -> CGPath {
    let path = CGMutablePath()
    let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: nsFont]))
    for run in CTLineGetGlyphRuns(line) as? [CTRun] ?? [] {
        let count = CTRunGetGlyphCount(run)
        var glyphs = [CGGlyph](repeating: 0, count: count)
        var positions = [CGPoint](repeating: .zero, count: count)
        CTRunGetGlyphs(run, CFRange(location: 0, length: 0), &glyphs)
        CTRunGetPositions(run, CFRange(location: 0, length: 0), &positions)
        for i in 0..<count {
            guard let g = CTFontCreatePathForGlyph(font, glyphs[i], nil) else { continue }
            path.addPath(g, transform: CGAffineTransform(translationX: origin.x + positions[i].x, y: origin.y).scaledBy(x: 1, y: -1))
        }
    }
    return path
}
let cardW = NSAttributedString(string: "Card", attributes: [.font: nsFont]).size().width
let letters = CGMutablePath()
letters.addPath(wordPath("Card", origin: .zero))
letters.addPath(wordPath("Drop", origin: CGPoint(x: cardW, y: fontSize * 0.25)))
var contours: [[[Double]]] = []
var cur: [[Double]] = []
var last = CGPoint.zero
func add(_ p: CGPoint) { cur.append([Double(p.x), Double(p.y)]); last = p }
letters.applyWithBlock { el in
    let e = el.pointee
    switch e.type {
    case .moveToPoint: if !cur.isEmpty { contours.append(cur) }; cur = []; add(e.points[0])
    case .addLineToPoint: add(e.points[0])
    case .addQuadCurveToPoint:
        let p0 = last, c = e.points[0], p1 = e.points[1]
        for s in 1...16 { let t = CGFloat(s)/16; let u = 1-t
            add(CGPoint(x: u*u*p0.x + 2*u*t*c.x + t*t*p1.x, y: u*u*p0.y + 2*u*t*c.y + t*t*p1.y)) }
    case .addCurveToPoint:
        let p0 = last, c1 = e.points[0], c2 = e.points[1], p1 = e.points[2]
        for s in 1...16 { let t = CGFloat(s)/16; let u = 1-t
            add(CGPoint(x: u*u*u*p0.x + 3*u*u*t*c1.x + 3*u*t*t*c2.x + t*t*t*p1.x, y: u*u*u*p0.y + 3*u*u*t*c1.y + 3*u*t*t*c2.y + t*t*t*p1.y)) }
    case .closeSubpath: break
    @unknown default: break
    }
}
if !cur.isEmpty { contours.append(cur) }
let data = try! JSONSerialization.data(withJSONObject: contours)
try! data.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
print("contours", contours.count, "cardWidth", cardW)
