import SwiftUI

// MARK: - Greetings Badge Renderer
//
// The editor's live preview and the print bake used to each independently
// re-run the SAME analytical layout formulas (GreetingsCaptionView /
// ExtrudedBigWordText) at two wildly different `printScale` values (a small
// fraction for the live-preview canvas, 1.0 for the full 2700x1800/1800x2700
// print resolution). Any non-linear term in that formula — a fixed pixel
// literal, a `max(...)` floor — behaves differently in proportion at those
// two scales, so the two renders could drift apart no matter how carefully
// the formula was tuned against one of them.
//
// Instead, the badge is rendered to a bitmap exactly ONCE, at the canonical
// print resolution (printScale = 1.0). Both the live editor and the print
// bake then just display THAT SAME bitmap — the editor scales it down to
// fit its small canvas, the print bake uses it at native size (or scaled to
// fit an inset/bordered print area) — so they can never diverge: they are
// the same pixels, just resized, not two independent re-derivations of the
// same formula.
@MainActor
enum GreetingsBadgeRenderer {
    /// Renders the badge at the canonical print resolution for the given
    /// orientation (2700x1800 landscape / 1800x2700 portrait, printScale =
    /// 1.0). Returns the rendered bitmap and its exact size (in points,
    /// with `renderer.scale = 1` so 1 point == 1 print pixel) — this exact
    /// size should be used for fixed-position placement instead of
    /// `GreetingsGeometry.estimatedBadgeSize()`'s approximation.
    // Minimum clearance the letters' own badge box keeps from its
    // (unrotated) edge — 1/4in at 300dpi. Purely cosmetic inset around the
    // letters; NOT what guarantees card-edge clearance (see cardEdgeClearance).
    static let letterEdgeClearance: CGFloat = 75

    // Guaranteed minimum clearance from the CARD's own left/right edges —
    // 1/2in (150pt) at 300dpi from the bleed edge (1/4in inside the safe zone).
    // Applies to both .center (via the maxBadgeWidth cap
    // below, since a centered badge's clearance is exactly (canvasWidth -
    // badgeWidth)/2) and .left/Tilt (via the rotated-bounding-box math in
    // GreetingsFixedPosition.center(), which reads this constant).
    static let cardEdgeClearance: CGFloat = 150

    /// The clearance actually used for a card: with a Classic border it is the shared
    /// safe-zone fraction (PostcardDraft.classicSafeZoneFraction) of the photo's width, the same
    /// rule captions and emoji use; otherwise the fixed cardEdgeClearance.
    static func edgeClearance(isLandscape: Bool, classicBorder: Bool) -> CGFloat {
        classicBorder ? PostcardDraft.classicSafeZoneFraction * (isLandscape ? 2775 : 1875) : cardEdgeClearance
    }

    // The editor's live preview is drawn at this share of the print resolution (the print
    // bake always uses 1). The image keeps its size in print px (points); only its pixel
    // count is lower, which makes each redraw while a slider moves much cheaper.
    static let editorScale: CGFloat = 0.5

    // Everything a render needs that doesn't depend on drag offsets.
    private struct RenderInputs {
        let overlay: GreetingsOverlay
        let isLandscape: Bool
        let preset: GreetingsPreset
        let actualSizes: (script: CGFloat, bigWord: CGFloat)
        let referenceSizes: (script: CGFloat, bigWord: CGFloat)
        let scriptColorOverride: Color?
        let scriptBorderColor: Color

        init(overlay: GreetingsOverlay, isLandscape: Bool, classicBorder: Bool = false) {
            self.overlay = overlay
            self.isLandscape = isLandscape
            preset = GreetingsPreset.resolve(presetID: overlay.presetID, customColor: overlay.customColor, customDrop: overlay.customDrop)
            // Sizes come from the sliders (or the defaults / an old banner's own
            // sizes); a long word still shrinks to fit between the card-edge
            // margins — see GreetingsOverlay.resolvedFontSizes.
            actualSizes = overlay.resolvedFontSizes(isLandscape: isLandscape, classicBorder: classicBorder)
            referenceSizes = overlay.resolvedFontSizes(isLandscape: isLandscape, reference: true, classicBorder: classicBorder)
            // "greetings from" script color — the user's explicit swatch pick,
            // or the current scheme's own default (preset.scriptColor, except
            // dark blue for contrast against the harvest-gold .cream badge)
            // when they haven't chosen one. Picking a new color scheme resets
            // scriptColorChoice to nil (see GreetingsCaptionEditPanel), so this
            // default re-takes effect until the user overrides it again.
            let schemeDefaultScriptColor: Color = overlay.badgeColorChoice == .cream ? .greetingsBlueDark : preset.scriptColor
            scriptColorOverride = overlay.scriptCustomColor ?? overlay.scriptColorChoice?.color ?? schemeDefaultScriptColor
            // Halo's color is fixed per scriptColorChoice (see
            // GreetingsScriptColor.haloColor), independent of badgeColorChoice —
            // only shows when the user has explicitly picked one of the 5 script
            // swatches (there's no defined halo for the unpicked scheme-default
            // color) AND the Halo toggle is on.
            scriptBorderColor = overlay.haloEnabled ? (overlay.haloChoice == .auto ? (overlay.scriptCustomColor.map { GreetingsScriptColor.autoHalo(for: $0) } ?? overlay.scriptColorChoice?.haloColor ?? .clear) : overlay.scriptHaloColor) : .clear
        }

        // Rendered WITHOUT the background rectangle (transparent) — the
        // caller draws that separately, live, so backgroundOpacity can be
        // dragged/animated without invalidating this cached bitmap at all.
        func view(_ sizes: (script: CGFloat, bigWord: CGFloat), showScript: Bool = true, showBigWord: Bool = true) -> GreetingsCaptionView {
            GreetingsCaptionView(
                word: overlay.word, rawScriptText: overlay.scriptText, preset: preset, bigWordFontSize: sizes.bigWord,
                scriptFontSize: sizes.script, isLandscape: isLandscape, printScale: 1.0,
                scriptColorOverride: scriptColorOverride,
                drawsBackground: false,
                // letterEdgeClearance (1/4in at 300dpi) of padding per side between
                // the letters and the badge's own (un-rotated) edge — for Tilt, the
                // real guarantee against the CARD's edges comes from the rotated-
                // bounding-box clearance math in GreetingsFixedPosition.center(...)
                // instead; this is just the letters' inset from their own badge box.
                extraHorizontalPad: GreetingsBadgeRenderer.letterEdgeClearance,
                isTilt: overlay.fixedPosition.isTilt,
                scriptBorderColor: scriptBorderColor,
                showScript: showScript, showBigWord: showBigWord)
        }
    }

    // Reference-layout sizes already measured, so dragging a size slider
    // doesn't re-render the reference layout on every tick.
    private static var referenceSizeCache: [String: CGSize] = [:]

    /// The banner's bitmap size: the natural size of the words at their
    /// current sizes, never smaller than the reference layout (the defaults,
    /// or an old banner's own sizes) — it grows only when the words need more.
    private static func bannerSize(_ inputs: RenderInputs, naturalSize: CGSize, scale: CGFloat) -> CGSize {
        let overlay = inputs.overlay
        if inputs.actualSizes == inputs.referenceSizes { return naturalSize }
        let cacheKey = "\(overlay.word)|\(overlay.scriptText)|\(inputs.isLandscape)|\(overlay.fixedPosition.isTilt)|\(overlay.bannerIsLegacy)"
        let referenceSize: CGSize
        if let cached = referenceSizeCache[cacheKey] {
            referenceSize = cached
        } else {
            let refRenderer = ImageRenderer(content: inputs.view(inputs.referenceSizes))
            refRenderer.scale = scale
            guard let refImage = refRenderer.uiImage else { return naturalSize }
            referenceSize = refImage.size
            if referenceSizeCache.count > 40 { referenceSizeCache.removeAll() }
            referenceSizeCache[cacheKey] = referenceSize
        }
        return CGSize(width: max(naturalSize.width, referenceSize.width), height: max(naturalSize.height, referenceSize.height))
    }

    // Draws `image` centered in a transparent bitmap of `size`.
    private static func centered(_ image: UIImage, in size: CGSize, scale: CGFloat) -> UIImage {
        if size == image.size { return image }
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(at: CGPoint(x: (size.width - image.size.width) / 2, y: (size.height - image.size.height) / 2))
        }
    }

    // MARK: Per-element layers (for dragging)

    /// The two elements as separate banner-size bitmaps, laid out exactly as
    /// in the combined render (the other element is just invisible), plus
    /// the box each one's visible pixels occupy inside the banner.
    struct Layers {
        let key: String
        let scale: CGFloat        // pixels per print px of the two bitmaps (1 = full size)
        let size: CGSize          // banner size, print px
        let bigWord: UIImage
        let script: UIImage
        let bigWordBounds: CGRect?   // nil when nothing is drawn (blank word)
        let scriptBounds: CGRect?
    }

    /// Everything that changes how the elements look or lay out — NOT the
    /// drag offsets. Two overlays with the same key have identical layers.
    static func layersKey(overlay: GreetingsOverlay, isLandscape: Bool, classicBorder: Bool = false) -> String {
        let custom = overlay.presetID == GreetingsPreset.customID
        return [
            overlay.word, overlay.scriptText, overlay.presetID,
            custom ? overlay.customColor.hexKey : "", custom ? (overlay.customDrop?.rawValue ?? "auto") : "",
            overlay.fixedPosition.rawValue, overlay.badgeColorChoice.rawValue,
            overlay.scriptColorChoice?.rawValue ?? "-", overlay.scriptCustomColor?.hexKey ?? "-", overlay.haloEnabled ? "halo\(overlay.haloChoice.rawValue)" : "nohalo",
            overlay.scriptSizePt.map { "\($0)" } ?? "-", overlay.bigWordHeightInches.map { "\($0)" } ?? "-",
            overlay.bannerIsLegacy ? "legacy" : "new", isLandscape ? "L" : "P", classicBorder ? "classic" : "std"
        ].joined(separator: "|")
    }

    private static var layersCache: [String: Layers] = [:]

    static func renderLayers(overlay: GreetingsOverlay, isLandscape: Bool, scale: CGFloat = 1, classicBorder: Bool = false) -> Layers? {
        let key = layersKey(overlay: overlay, isLandscape: isLandscape, classicBorder: classicBorder)
        let cacheKey = "\(key)|\(scale)"
        if let cached = layersCache[cacheKey] { return cached }
        let inputs = RenderInputs(overlay: overlay, isLandscape: isLandscape, classicBorder: classicBorder)
        let natural = ImageRenderer(content: inputs.view(inputs.actualSizes))
        natural.scale = scale
        guard let naturalImage = natural.uiImage else { return nil }
        let size = bannerSize(inputs, naturalSize: naturalImage.size, scale: scale)

        func layer(showScript: Bool, showBigWord: Bool) -> UIImage? {
            let r = ImageRenderer(content: inputs.view(inputs.actualSizes, showScript: showScript, showBigWord: showBigWord)
                .frame(width: size.width, height: size.height))
            r.scale = scale
            return r.uiImage
        }
        guard let bigWord = layer(showScript: false, showBigWord: true),
              let script = layer(showScript: true, showBigWord: false) else { return nil }
        let layers = Layers(key: key, scale: scale, size: size, bigWord: bigWord, script: script,
                            bigWordBounds: visibleBounds(of: bigWord), scriptBounds: visibleBounds(of: script))
        if layersCache.count > 6 { layersCache.removeAll() }
        layersCache[cacheKey] = layers
        return layers
    }

    /// Box of the pixels that are actually drawn (any alpha), in print px (the image's size in points).
    private static func visibleBounds(of image: UIImage) -> CGRect? {
        guard let cg = image.cgImage else { return nil }
        let w = cg.width, h = cg.height
        guard w > 0, h > 0 else { return nil }
        var pixels = [UInt8](repeating: 0, count: w * h)
        let drawn = pixels.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue) else { return false }
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return nil }
        var minX = w, minY = h, maxX = -1, maxY = -1
        for y in 0..<h {
            let row = y * w
            for x in 0..<w where pixels[row + x] > 8 {
                if x < minX { minX = x }
                if x > maxX { maxX = x }
                if y < minY { minY = y }
                maxY = y
            }
        }
        guard maxX >= minX, maxY >= minY else { return nil }
        // Pixels -> print px (points): the picture may have fewer pixels than points.
        let k = image.size.width / CGFloat(w)
        return CGRect(x: CGFloat(minX) * k, y: CGFloat(minY) * k, width: CGFloat(maxX - minX + 1) * k, height: CGFloat(maxY - minY + 1) * k)
    }

    /// `offset` limited so `bounds` moved by it stays inside the banner.
    static func clamp(_ offset: CGSize, bounds: CGRect?, banner: CGSize) -> CGSize {
        guard let b = bounds else { return .zero }
        let minDX = -b.minX, maxDX = banner.width - b.maxX
        let minDY = -b.minY, maxDY = banner.height - b.maxY
        return CGSize(width: min(max(offset.width, min(minDX, maxDX)), max(minDX, maxDX)),
                      height: min(max(offset.height, min(minDY, maxDY)), max(minDY, maxDY)))
    }

    /// Composites the two layers (big word underneath, "greetings from" on
    /// top) at the given offsets, clamped to the banner.
    static func composite(_ layers: Layers, scriptOffset: CGSize, bigWordOffset: CGSize) -> UIImage {
        let sOff = clamp(scriptOffset, bounds: layers.scriptBounds, banner: layers.size)
        let bOff = clamp(bigWordOffset, bounds: layers.bigWordBounds, banner: layers.size)
        let format = UIGraphicsImageRendererFormat()
        format.scale = layers.scale
        format.opaque = false
        return UIGraphicsImageRenderer(size: layers.size, format: format).image { _ in
            layers.bigWord.draw(at: CGPoint(x: bOff.width, y: bOff.height))
            layers.script.draw(at: CGPoint(x: sOff.width, y: sOff.height))
        }
    }

    static func render(overlay: GreetingsOverlay, isLandscape: Bool, scale: CGFloat = 1, classicBorder: Bool = false) -> (image: UIImage, size: CGSize)? {
        // Dragged elements: composite the two cached layers at their offsets.
        if overlay.scriptOffset != .zero || overlay.bigWordOffset != .zero,
           let layers = renderLayers(overlay: overlay, isLandscape: isLandscape, scale: scale, classicBorder: classicBorder) {
            let image = composite(layers, scriptOffset: overlay.scriptOffset, bigWordOffset: overlay.bigWordOffset)
            return (image, layers.size)
        }

        let inputs = RenderInputs(overlay: overlay, isLandscape: isLandscape, classicBorder: classicBorder)
        let renderer = ImageRenderer(content: inputs.view(inputs.actualSizes))
        renderer.scale = scale
        guard let image = renderer.uiImage else { return nil }
        // The banner is never smaller than the reference layout and grows only
        // when the current sizes need more room. Words smaller than the
        // reference sit centered in a bitmap of the reference size, so the
        // banner and the room to arrange the words stay fixed.
        let size = bannerSize(inputs, naturalSize: image.size, scale: scale)
        return (centered(image, in: size, scale: scale), size)
    }
}
