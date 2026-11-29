import Foundation
import AppKit
import CoreGraphics
import CoreText
import ImageIO
import UniformTypeIdentifiers

CTFontManagerRegisterFontsForURL(URL(fileURLWithPath: CommandLine.arguments[1]) as CFURL, .process, nil)
let fontSize: CGFloat = 130
let font = CTFontCreateWithName("Inter-ExtraBold" as CFString, fontSize, nil)
let nsFont = unsafeBitCast(font, to: NSFont.self)
let W = 800, H = 360
let cg = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
cg.translateBy(x: 0, y: CGFloat(H)); cg.scaleBy(x: 1, y: -1)
// two-tone "photo" background to judge the edge on light and dark
cg.setFillColor(CGColor(red: 0.25, green: 0.25, blue: 0.27, alpha: 1)); cg.fill(CGRect(x: 0, y: 0, width: W/2, height: H))
cg.setFillColor(CGColor(red: 0.85, green: 0.8, blue: 0.7, alpha: 1)); cg.fill(CGRect(x: W/2, y: 0, width: W/2, height: H))
let origin = CGPoint(x: 40, y: 170)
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
// parse "M x y L x y ... Z" (units 1/1000 em, origin = left end of Card's baseline)
let d = try! String(contentsOfFile: CommandLine.arguments[3])
let sticker = CGMutablePath()
let k = fontSize / 1000
var tokens = d.split(whereSeparator: { $0 == " " }).map(String.init)
var i = 0
while i < tokens.count {
    var t = tokens[i]
    if t.hasPrefix("M") || t.hasPrefix("L") {
        let cmd = t.first!; t.removeFirst()
        var xs = t; var ys = ""
        if xs.isEmpty { i += 1; xs = tokens[i] }
        i += 1; ys = tokens[i]
        let p = CGPoint(x: origin.x + CGFloat(Double(xs)!) * k, y: origin.y + CGFloat(Double(ys)!) * k)
        if cmd == "M" { sticker.move(to: p) } else { sticker.addLine(to: p) }
    } else if t == "Z" { sticker.closeSubpath() }
    else if t.hasPrefix("L") == false {
        // bare "Ln" handled above; skip anything else
    }
    i += 1
}
cg.addPath(sticker); cg.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1)); cg.fillPath()
let cardW = NSAttributedString(string: "Card", attributes: [.font: nsFont]).size().width
let letters = CGMutablePath()
letters.addPath(wordPath("Card", origin: origin))
letters.addPath(wordPath("Drop", origin: CGPoint(x: origin.x + cardW, y: origin.y + fontSize * 0.25)))
cg.addPath(letters); cg.setFillColor(CGColor(red: 0, green: 122/255, blue: 1, alpha: 1)); cg.fillPath()
let out = CGImageDestinationCreateWithURL(URL(fileURLWithPath: CommandLine.arguments[2]) as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(out, cg.makeImage()!, nil); CGImageDestinationFinalize(out)
