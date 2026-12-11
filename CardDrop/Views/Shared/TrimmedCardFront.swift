import UIKit

extension UIImage {
    /// The saved card front is the full bleed canvas (2775x1875 px, 1875x2775 portrait). People should see
    /// only what prints: the 4x6 cut, the same trim Style It shows (`PostcardDraft.styleItTrimInsetPx` off
    /// every side of the 2775 canvas, kept as a fraction so it holds at any resolution). Cropping a CGImage
    /// shares the pixel data, so this is cheap. Anything that isn't bleed-shaped (e.g. a raw photo
    /// fallback) is returned unchanged, so it is safe to call on any image. Display only: sharing and
    /// printing keep using the original.
    var trimmedToCardCut: UIImage {
        guard imageOrientation == .up, let cg = cgImage else { return self }
        let w = CGFloat(cg.width), h = CGFloat(cg.height)
        let canvas = h > w
            ? CGSize(width: CardRenderer.frontShortSideBleed, height: CardRenderer.frontLongSideBleed)
            : CGSize(width: CardRenderer.frontLongSideBleed, height: CardRenderer.frontShortSideBleed)
        let ratio = w / h, canvasRatio = canvas.width / canvas.height
        guard abs(ratio - canvasRatio) / canvasRatio < 0.02 else { return self }
        let dx = (w * PostcardDraft.styleItTrimInsetPx / canvas.width).rounded()
        let dy = (h * PostcardDraft.styleItTrimInsetPx / canvas.height).rounded()
        let rect = CGRect(x: dx, y: dy, width: w - 2 * dx, height: h - 2 * dy)
        guard let cropped = cg.cropping(to: rect) else { return self }
        return UIImage(cgImage: cropped, scale: scale, orientation: .up)
    }
}
