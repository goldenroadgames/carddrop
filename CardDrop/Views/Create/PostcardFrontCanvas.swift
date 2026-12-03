import SwiftUI
import CoreImage.CIFilterBuiltins

struct PostcardFrontCanvas: View {
    let image: UIImage?
    let overlays: [TextOverlay]
    let qrOverlays: [QROverlay]
    let burstOverlays: [BurstCaptionOverlay]
    let greetingsOverlays: [GreetingsOverlay]
    var emojiGroups: [EmojiGroup] = []
    // "Put subject in front" — already baked (see PostcardDraft.
    // renderSubjectCutoutComposedImage) to this canvas's own size, with a
    // transparent background and the subject positioned exactly where it
    // sits on the photo beneath it. nil when no cutout exists.
    var subjectCutoutImage: UIImage? = nil
    let size: CGSize
    var border: PostcardBorder = .fullBleed
    var orientation: PostcardOrientation = .landscape
    var borderText: String = ""
    var borderFontName: String = "Georgia"
    var borderTextColor: Color = .black
    var onQRLongPress: ((String) -> Void)? = nil
    // The QR's size as a share of the short side; the 4x6 print export passes a larger share so
    // the QR is the same 225 px on both card sizes.
    var qrSizeFraction: CGFloat = QROverlay.fixedNormalizedSize

    init(image: UIImage?, overlays: [TextOverlay], qrOverlays: [QROverlay] = [],
         burstOverlays: [BurstCaptionOverlay] = [], greetingsOverlays: [GreetingsOverlay] = [],
         emojiGroups: [EmojiGroup] = [],
         subjectCutoutImage: UIImage? = nil, size: CGSize,
         border: PostcardBorder = .fullBleed, orientation: PostcardOrientation = .landscape,
         borderText: String = "", borderFontName: String = "Georgia", borderTextColor: Color = .black,
         onQRLongPress: ((String) -> Void)? = nil,
         qrSizeFraction: CGFloat = QROverlay.fixedNormalizedSize) {
        self.image = image
        self.overlays = overlays
        self.qrOverlays = qrOverlays
        self.burstOverlays = burstOverlays
        self.greetingsOverlays = greetingsOverlays
        self.emojiGroups = emojiGroups
        self.subjectCutoutImage = subjectCutoutImage
        self.size = size
        self.border = border
        self.orientation = orientation
        self.borderText = borderText
        self.borderFontName = borderFontName
        self.borderTextColor = borderTextColor
        self.onQRLongPress = onQRLongPress
        self.qrSizeFraction = qrSizeFraction
    }

    private var imageAreaSize: CGSize {
        let insetFractions: (x: Double, y: Double)
        switch border {
        case .fullBleed:
            return size
        case .whiteBorder:
            switch orientation {
            case .landscape: insetFractions = (0.30/6.0, 0.30/4.0)   // Classic: 5% of the width (was 0.25, 4.17%, 24Nov26)
            case .portrait:  insetFractions = (0.30/4.0, 0.30/6.0)
            }
        case .customText, .decorative:
            switch orientation {
            case .landscape: insetFractions = (3.0/8.0/6.0, 3.0/8.0/4.0)
            case .portrait:  insetFractions = (3.0/8.0/4.0, 3.0/8.0/6.0)
            }
        }
        let insetX = size.width  * insetFractions.x
        let insetY = size.height * insetFractions.y
        return CGSize(width: size.width - 2 * insetX, height: size.height - 2 * insetY)
    }

    var body: some View {
        ZStack {
            if border == .whiteBorder || border == .customText || border == .decorative { Color.white }
            ZStack {
                if let img = image {
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFill()
                        .frame(width: imageAreaSize.width, height: imageAreaSize.height)
                        .clipped()
                } else {
                    Color.black.frame(width: imageAreaSize.width, height: imageAreaSize.height)
                }
                ForEach(burstOverlays) { burst in
                    let preset = BurstPreset.find(burst.presetID)
                    let bh = burst.normalizedHeight * imageAreaSize.height
                    BurstCaptionView(text: burst.text, preset: preset, burstHeight: bh)
                        .rotationEffect(Angle(degrees: burst.rotation))
                        .position(
                            x: burst.normalizedPosition.x * imageAreaSize.width,
                            y: burst.normalizedPosition.y * imageAreaSize.height
                        )
                }
                ForEach(greetingsOverlays) { greeting in
                    greetingsBadgeView(greeting)
                }
                // "Put subject in front" — already baked/positioned to
                // exactly this canvas's imageAreaSize (see
                // PostcardDraft.renderSubjectCutoutComposedImage); no
                // further transform needed here, unlike the live editor's
                // own gesture-scaled version of this same layer.
                if let cutout = subjectCutoutImage {
                    Image(uiImage: cutout)
                        .resizable()
                        .frame(width: imageAreaSize.width, height: imageAreaSize.height)
                }
                // Emoji wand groups: below captions and the QR code.
                if !emojiGroups.isEmpty {
                    EmojiGroupsCanvas(groups: emojiGroups, canvasSize: imageAreaSize)
                }
                ForEach(overlays) { overlay in
                    overlayView(overlay)
                }
                // QR (invisible ink) sits above captions and emoji.
                ForEach(qrOverlays) { qr in
                    if let img = makeQRImage(for: qr) {
                        let sz = qrSizeFraction * min(imageAreaSize.width, imageAreaSize.height)
                        Image(uiImage: img)
                            .interpolation(.none)
                            .resizable()
                            .frame(width: sz, height: sz)
                            .cornerRadius(4)
                            .onLongPressGesture(minimumDuration: 0.5) {
                                onQRLongPress?(qr.content)
                            }
                            .position(
                                x: qr.normalizedPosition.x * imageAreaSize.width,
                                y: qr.normalizedPosition.y * imageAreaSize.height
                            )
                    }
                }
            }
            .frame(width: imageAreaSize.width, height: imageAreaSize.height)
            .clipped()

            if (border == .customText || border == .decorative) && !borderText.isEmpty {
                CustomTextBorderView(
                    cardSize: size,
                    orientation: orientation,
                    text: borderText,
                    fontName: borderFontName,
                    textColor: borderTextColor
                )
            }
        }
        .frame(width: size.width, height: size.height)
    }

    private func makeQRImage(for qr: QROverlay) -> UIImage? {
        guard !qr.content.isEmpty,
              let data = qr.content.data(using: .utf8) else { return nil }
        let filter = CIFilter.qrCodeGenerator()
        filter.setValue(data, forKey: "inputMessage")
        filter.setValue("M",  forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        let ctx = CIContext()
        guard let cg = ctx.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cg)
    }

    @ViewBuilder
    private func greetingsBadgeView(_ greeting: GreetingsOverlay) -> some View {
        // Rendered once as a bitmap at the canonical print resolution (see
        // GreetingsBadgeRenderer) — the exact same code path/bitmap the live
        // editor scales down to preview, so the two can never drift apart.
        // Scaled here only if imageAreaSize is smaller than the true print
        // resolution (e.g. a bordered/inset front).
        let isLandscapeGreetings = imageAreaSize.width >= imageAreaSize.height
        let greetingsReferenceWidth: CGFloat = isLandscapeGreetings ? 2775 : 1875
        let greetingsDisplayScale = imageAreaSize.width / greetingsReferenceWidth
        if let rendered = GreetingsBadgeRenderer.render(overlay: greeting, isLandscape: isLandscapeGreetings, classicBorder: border == .whiteBorder) {
            // Badge always sizes itself to its true rendered content —
            // Tilt's clearance from the card's left/right edges is
            // guaranteed by the rotated-bounding-box math in
            // GreetingsFixedPosition.center().
            let baseCenter = greeting.fixedPosition.center(badgeSize: rendered.size, canvasSize: CGSize(width: greetingsReferenceWidth, height: greetingsReferenceWidth * imageAreaSize.height / imageAreaSize.width), classicBorder: border == .whiteBorder)
            let center = CGPoint(x: baseCenter.x + greeting.groupOffset.width, y: baseCenter.y + greeting.groupOffset.height)
            let w = rendered.size.width * greetingsDisplayScale
            let h = rendered.size.height * greetingsDisplayScale

            // Banners are always transparent: just the words' bitmap, rotated
            // (Tilt) and placed at `center`.
            let rotationDeg = greeting.fixedPosition.rotationDegrees(isLandscape: isLandscapeGreetings)
            Image(uiImage: rendered.image)
                .resizable()
                .frame(width: w, height: h)
                .rotationEffect(Angle(degrees: rotationDeg))
                .position(x: center.x * greetingsDisplayScale, y: center.y * greetingsDisplayScale)
        }
    }

    @ViewBuilder
    private func overlayView(_ overlay: TextOverlay) -> some View {
        // Editor-canvas-native size -> print-resolution-canvas size
        // multiplier. See TextOverlayBubbleView's doc comment: that shared
        // view is what guarantees this stays in sync with the live editor.
        let fontScale: CGFloat = overlay.canvasWidth > 0
            ? imageAreaSize.width / overlay.canvasWidth
            : 1
        TextOverlayBubbleView(
            overlay: overlay,
            scale: fontScale,
            boxWidth: overlay.normalizedWidth * imageAreaSize.width
        )
        .rotationEffect(Angle(degrees: overlay.rotation))
        .position(
            x: overlay.normalizedPosition.x * imageAreaSize.width,
            y: overlay.normalizedPosition.y * imageAreaSize.height
        )
    }
}
