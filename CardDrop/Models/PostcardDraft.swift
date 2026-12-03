import SwiftUI
import Combine

enum PostcardOrientation {
    case landscape  // 6x4
    case portrait   // 4x6

    var aspectRatio: CGFloat {
        switch self {
        case .landscape: return 6.0 / 4.0  // 1.5
        case .portrait:  return 4.0 / 6.0  // 0.667
        }
    }
}

enum PostcardBorder: String {
    case fullBleed
    case whiteBorder
    case customText
    case decorative
}

// Fill color for any part of the canvas the photo doesn't cover (moved/
// resized to leave a gap) — solid, no opacity control. Same 5 colors, same
// order, as the Greetings badge background (see GreetingsBadgeColor) —
// blue/maroon/cream delegate directly to that enum's own color values so
// the two pickers can never drift apart; white/black are just literal
// here since GreetingsBadgeColor already defines its own identical ones.
enum CanvasBackgroundColor: String, CaseIterable, Identifiable, Codable {
    // Default — lets the back photo layer (see PostcardDraft.rendered(at:))
    // show through any gap instead of a flat color.
    case transparent
    case white, black, blue, maroon, cream

    var id: String { rawValue }

    var color: Color {
        switch self {
        case .transparent: return .clear
        case .white:  return .white
        case .black:  return .black
        case .blue:   return GreetingsBadgeColor.blue.color
        case .maroon: return GreetingsBadgeColor.maroon.color
        case .cream:  return GreetingsBadgeColor.cream.color
        }
    }
}

// Cardback message font choice — PRINT (AmericanTypewriter) or SCRIPT
// (DancingScript-Bold). The two fonts need different (fontSize, lineHeight)
// tuning per canvas, and on the 6x9 back a different message-polygon/band
// geometry too (a script font's letterforms need more vertical room, which
// nudges where the branding band sits) — see each canvas's own per-style
// constants, keyed off this enum, rather than a single shared value.
enum CardbackMessageFont: String, CaseIterable, Identifiable, Codable, Hashable {
    case print
    case script

    var id: String { rawValue }

    var uiFontName: String {
        switch self {
        case .print:  return "AmericanTypewriter"
        case .script: return "DancingScript-Bold"
        }
    }
}

enum ModerationState {
    case untested   // not yet checked, or content changed since last check
    case passed     // checked and clean — skip re-check until content changes
}

class PostcardDraft: ObservableObject {
    /// Stable identity for this card. Generated once at draft creation,
    /// persisted in the snapshot, used as the Supabase storage key.
    /// Never changes — sending is immutable, edits require a duplicate.
    var cardID: UUID = UUID()

    // Minimum pixel dimensions for acceptable print quality on a 6x9 postcard
    // at ~200 DPI (300 DPI ideal = 1800×2700). Below this we warn, but still
    // allow proceeding — first when the photo is picked (ChoosePhotoStepView),
    // again when the user taps Mail Real Postcard (SendOptionsView).
    static let minPrintPixelsLong: CGFloat = 1800
    static let minPrintPixelsShort: CGFloat = 1200

    static func isImageLowResolutionForPrint(_ image: UIImage) -> Bool {
        let width  = image.size.width  * image.scale
        let height = image.size.height * image.scale
        return max(width, height) < minPrintPixelsLong || min(width, height) < minPrintPixelsShort
    }

    /// True when the card's photo is below the recommended print size.
    var isLowResolutionForPrint: Bool {
        guard let image else { return false }
        return Self.isImageLowResolutionForPrint(image)
    }

    @Published var image: UIImage? {
        // A new/replaced photo invalidates any existing subject cutout —
        // it was masked from the OLD photo's pixels, so it no longer
        // corresponds to anything on screen.
        didSet { imageModeratedState = .untested; subjectCutoutImage = nil; subjectCutoutComposedImage = nil }
    }
    @Published var composedImage: UIImage? {
        didSet { imageModeratedState = .untested }
    }
    // "Put subject in front" — Vision-segmented cutout of `image`'s main
    // subject, same pixel size/orientation as `image`, transparent outside
    // the subject, with `filter` already baked in so it visually matches
    // the photo beneath it. Not independently positioned/rotated: it is
    // always drawn using the exact same imageScale/imageOffset transform as
    // the photo layer itself (see `renderedCutout(at:)` below and its editor
    // counterpart), so panning/zooming the photo carries the cutout along
    // with it automatically — no separate drag/resize/rotate handling needed.
    @Published var subjectCutoutImage: UIImage?
    // Baked composite at whatever frameSize composedImage was last rendered
    // at — canvas-sized, transparent background, subject positioned exactly
    // like the front photo layer. This is what the print bake (and any
    // preview built from PostcardFrontCanvas) actually draws; the live
    // editor instead renders subjectCutoutImage directly with a live
    // scaleEffect/offset (see TextOverlayStepView), matching how the photo
    // layer itself is handled in both places.
    @Published var subjectCutoutComposedImage: UIImage?
    @Published var orientation: PostcardOrientation = .landscape
    @Published var imageScale: CGFloat = 1.0
    @Published var imageOffset: CGSize = .zero
    @Published var filter: PostcardFilter = .none
    @Published var border: PostcardBorder = .fullBleed
    @Published var canvasBackgroundColor: CanvasBackgroundColor = .transparent
    // Whether the photo gap above the front layer shows a vertically-
    // flipped reflection of the front layer's own top edge, or just the
    // plain independently-scaled back layer with no mirroring. Only really
    // visible/relevant with a Tilt Greetings badge, which is why its toggle
    // lives in that edit panel rather than a general Style It control.
    @Published var borderText: String = "" {
        didSet { moderationState = .untested }
    }
    @Published var borderFontName: String = "Georgia"
    @Published var borderTextColor: Color = .black
    @Published var decorativePresetID: String = ""
    // Every typed-text field below resets moderationState when it changes, so
    // the content-safety check re-runs before the card can move on.
    @Published var textOverlays: [TextOverlay] = [] {
        didSet { moderationState = .untested }
    }
    @Published var burstOverlays: [BurstCaptionOverlay] = [] {
        didSet { moderationState = .untested }
    }
    @Published var greetingsOverlays: [GreetingsOverlay] = [] {
        didSet { moderationState = .untested }
    }
    @Published var qrOverlays: [QROverlay] = [] {
        didSet { moderationState = .untested }
    }
    // Emoji wand groups. Picked from a curated list (no typed text), so no
    // moderation reset.
    @Published var emojiGroups: [EmojiGroup] = []

    // Transient — not persisted. Not @Published (no view observes it directly).
    var moderationState: ModerationState = .untested
    var imageModeratedState: ModerationState = .untested

    /// Every piece of text the user typed that ends up on the card: message,
    /// invisible-ink and QR text, Add Text / burst captions, the Greetings
    /// banner words, the To/From nicknames, the border text and the canned
    /// greeting/phrase text on the card back. The one list
    /// the content-safety check runs over (CreateFlowView, MessageStepView).
    var userTypedTexts: [String] {
        userTypedTextItems.map { $0.text }
    }

    /// The same texts as userTypedTexts, in the same order, each with the name
    /// of the field it came from — used to tell the person WHICH field a
    /// moderation flag was for ("The message was flagged for ...").
    var userTypedTextItems: [(label: String, text: String)] {
        var items: [(label: String, text: String)] = [
            ("The message", message),
            ("The \"From\" name", senderNickname),
            ("The \"To\" name", recipientNickname),
            ("The border text", borderText),
            ("The greeting", greetingSalutation),
            ("The greeting", greetingClosing),
            ("The phrase", phraseText),
        ]
        if includeBackMessageQR { items.append(("The back message", backMessageQRContent)) }
        items += qrOverlays.map { ("A QR code text", $0.content) }
        items += textOverlays.map { ("A caption", $0.text) }
        items += burstOverlays.map { ("A caption", $0.text) }
        items += greetingsOverlays.flatMap { [("A greetings banner", $0.word), ("A greetings banner", $0.scriptText)] }
        return items.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    // Transient — not persisted. Write Card's From nickname is required
    // to move forward (To is optional; not backward); this flips true on a
    // blocked forward-navigation attempt — from either the step's own Next
    // button or the wizard's forward chevron — and clear as soon as the
    // corresponding field is edited. @Published since MessageStepView's
    // field observes it directly to draw a red outline.
    @Published var showSenderNicknameError = false

    // Casual nicknames, entered in the first flow step
    @Published var senderNickname: String = "" {
        didSet { moderationState = .untested }
    }
    @Published var recipientNickname: String = "" {
        didSet { moderationState = .untested }
    }

    // Back side
    @Published var message: String = "" {
        didSet { moderationState = .untested }
    }
    @Published var messageFont: CardbackMessageFont = .script   // new cards default to Script
    // Font size slider on the Write step: scales the message font and line height (1 = default).
    @Published var messageFontScale: CGFloat = 1

    // Digital-only cardback ink-free-zone content: an optional greeting
    // combo (salutation + closing) and an optional standalone phrase.
    // The *Salutation/Closing/Text fields hold the resolved (placeholder-
    // filled) display text — PostcardBackCanvas reads those directly rather
    // than re-fetching zz_cardback_greetings/zz_cardback_phrases itself.
    @Published var greetingId: UUID?
    // The canned greeting/phrase text printed on the card back is checked
    // like any other card text (see userTypedTexts), so these also reset
    // moderationState when they change.
    @Published var greetingSalutation: String = "" {
        didSet { moderationState = .untested }
    }
    @Published var greetingClosing: String = "" {
        didSet { moderationState = .untested }
    }
    @Published var phraseCategory: String = "All"
    @Published var phraseId: UUID?
    @Published var phraseText: String = "" {
        didSet { moderationState = .untested }
    }
    @Published var senderFirstName: String = ""
    @Published var senderLastName: String = ""
    @Published var senderStreet: String = ""
    @Published var senderCity: String = ""
    @Published var senderState: String = ""
    @Published var senderZip: String = ""
    @Published var senderCountry: String = ""
    @Published var recipientFirstName: String = ""
    @Published var recipientLastName: String = ""
    @Published var recipientStreet: String = ""
    @Published var recipientCity: String = ""
    @Published var recipientState: String = ""
    @Published var recipientZip: String = ""
    @Published var recipientCountry: String = ""

    var senderName: String { [senderFirstName, senderLastName].filter { !$0.isEmpty }.joined(separator: " ") }
    var recipientName: String { [recipientFirstName, recipientLastName].filter { !$0.isEmpty }.joined(separator: " ") }

    var formattedSenderAddress: String {
        Self.formatAddress(street: senderStreet, city: senderCity, state: senderState, zip: senderZip, country: senderCountry)
    }
    var formattedRecipientAddress: String {
        Self.formatAddress(street: recipientStreet, city: recipientCity, state: recipientState, zip: recipientZip, country: recipientCountry)
    }
    static func formatAddress(street: String, city: String, state: String, zip: String, country: String) -> String {
        var lines: [String] = []
        if !street.isEmpty { lines.append(street) }
        let cityStateZip = [city, [state, zip].filter { !$0.isEmpty }.joined(separator: "  ")]
            .filter { !$0.isEmpty }.joined(separator: ", ")
        if !cityStateZip.isEmpty { lines.append(cityStateZip) }
        if !country.isEmpty { lines.append(country) }
        return lines.joined(separator: "\n")
    }
    @Published var senderEmail: String = ""
    @Published var senderPhone: String = ""
    @Published var recipientEmail: String = ""
    @Published var recipientPhone: String = ""

    @Published var includeQRCode: Bool = true
    @Published var qrCodeContent: String = ""
    @Published var includeBackMessageQR: Bool = false {
        didSet { moderationState = .untested }
    }
    @Published var backMessageQRContent: String = "" {
        didSet { moderationState = .untested }
    }

    /// Returns a new unsent draft with all content copied and recipient fields cleared.
    /// The clone gets a fresh cardID so it is independent of the original.
    func cloneForNewRecipient() -> PostcardDraft {
        let c = PostcardDraft()
        // cardID is a fresh UUID() from PostcardDraft()
        c.image              = image
        c.composedImage      = composedImage
        c.subjectCutoutImage = subjectCutoutImage
        c.subjectCutoutComposedImage = subjectCutoutComposedImage
        c.orientation        = orientation
        c.imageScale         = imageScale
        c.imageOffset        = imageOffset
        c.filter             = filter
        c.border             = border
        c.canvasBackgroundColor = canvasBackgroundColor
        c.borderText         = borderText
        c.borderFontName     = borderFontName
        c.borderTextColor    = borderTextColor
        c.decorativePresetID = decorativePresetID
        c.textOverlays       = textOverlays
        c.burstOverlays      = burstOverlays
        c.greetingsOverlays  = greetingsOverlays
        c.qrOverlays         = qrOverlays
        c.emojiGroups        = emojiGroups
        c.senderNickname     = senderNickname
        c.message            = message
        c.messageFont        = messageFont
        c.messageFontScale   = messageFontScale
        // Greeting text is recipient-specific (uses recipientNickname, which
        // is intentionally left blank below), so only the selection carries
        // over — MessageStepView recomputes greetingSalutation/Closing once
        // a new recipientNickname is entered. Phrase text has no such
        // dependency and copies straight across.
        c.greetingId         = greetingId
        c.phraseCategory     = phraseCategory
        c.phraseId           = phraseId
        c.phraseText         = phraseText
        c.senderFirstName    = senderFirstName
        c.senderLastName     = senderLastName
        c.senderStreet       = senderStreet
        c.senderCity         = senderCity
        c.senderState        = senderState
        c.senderZip          = senderZip
        c.senderCountry      = senderCountry
        c.senderEmail        = senderEmail
        c.senderPhone        = senderPhone
        c.includeQRCode      = includeQRCode
        c.qrCodeContent      = qrCodeContent
        c.includeBackMessageQR  = includeBackMessageQR
        c.backMessageQRContent  = backMessageQRContent
        // Formal recipient name/address/email/phone are intentionally left
        // blank — a copy is likely headed to a different/uncertain recipient.
        // The "To" nickname carries over though, since it's just the card's
        // starting text and the common case is re-sending the same card.
        c.recipientNickname  = recipientNickname
        return c
    }

    /// Returns a new unsent draft that's a precise replica of a sent card —
    /// every field copied, including the "To" nickname, greeting text, and
    /// whatever recipient contact info (formal name/address/email/phone) was
    /// captured via the contact picker. Used for "Copy & Edit" on an already-
    /// sent card, where the point is to reopen exactly what was sent (in
    /// Style It) rather than start over with a blank recipient — unlike
    /// cloneForNewRecipient(), which is for actually sending to someone new.
    /// The clone still gets a fresh cardID so it's independent of the original.
    func cloneExact() -> PostcardDraft {
        let c = cloneForNewRecipient()
        c.greetingSalutation   = greetingSalutation
        c.greetingClosing      = greetingClosing
        c.recipientFirstName   = recipientFirstName
        c.recipientLastName    = recipientLastName
        c.recipientStreet      = recipientStreet
        c.recipientCity        = recipientCity
        c.recipientState       = recipientState
        c.recipientZip         = recipientZip
        c.recipientCountry     = recipientCountry
        c.recipientEmail       = recipientEmail
        c.recipientPhone       = recipientPhone
        return c
    }

    /// Renders the positioned/scaled photo into a UIImage at the postcard aspect ratio.
    func renderComposedImage(frameSize: CGSize) {
        composedImage = rendered(at: frameSize)
    }

    /// Re-bakes subjectCutoutComposedImage (see its own doc comment) at the
    /// same frameSize composedImage itself is baked at — call any time
    /// subjectCutoutImage changes, or alongside renderComposedImage() after
    /// a pan/zoom gesture, so the two stay pixel-aligned.
    func renderSubjectCutoutComposedImage(frameSize: CGSize) {
        subjectCutoutComposedImage = renderedCutout(at: frameSize)
    }

    /// Safe zone for a card with a Classic border: this fraction of the photo's width (the area
    /// inside the border), measured in from the photo edge. Every safe-zone limit (captions,
    /// single emoji, QR corners, the dashed guide) reads this one number.
    static let classicSafeZoneFraction: CGFloat = 0.03

    /// Style It shows the card as if it were the 4x6 and hides what the cut removes: 0.125" of
    /// bleed per side is 55.5 print pixels on the 2775-wide bleed canvas (a 6x9 card is cut
    /// 37.5 px, so it keeps slightly more than the editor shows).
    static let styleItTrimInsetPx: CGFloat = 55.5

    /// The photo area inside `frameSize` once the border's inset is taken off.
    func imageAreaSize(in frameSize: CGSize) -> CGSize {
        let fractions: (x: Double, y: Double)
        switch border {
        case .fullBleed:   return frameSize
        case .whiteBorder:
            switch orientation {
            case .landscape: fractions = (0.30/6.0, 0.30/4.0)   // Classic: 5% of the width (was 0.25, 4.17%, 24Nov26); keep in step with PostcardFrontCanvas
            case .portrait:  fractions = (0.30/4.0, 0.30/6.0)
            }
        case .customText, .decorative:
            switch orientation {
            case .landscape: fractions = (3.0/8.0/6.0, 3.0/8.0/4.0)
            case .portrait:  fractions = (3.0/8.0/4.0, 3.0/8.0/6.0)
            }
        }
        let insetX = frameSize.width  * fractions.x
        let insetY = frameSize.height * fractions.y
        return CGSize(width: frameSize.width - 2 * insetX, height: frameSize.height - 2 * insetY)
    }

    /// composedImage and subjectCutoutComposedImage are baked, never saved: a
    /// draft loaded from disk has the saved scale/offset/cutout but neither
    /// bake, so anything that renders it without passing through Style It
    /// (Send Again, a mail export) would print the raw photo with no cutout.
    /// Re-bakes whichever is missing at the same canonical size Style It uses.
    @MainActor
    func ensureBakedImages() {
        guard image != nil else { return }
        let reference: CGSize = orientation == .landscape
            ? CGSize(width: CardRenderer.frontLongSideBleed, height: CardRenderer.frontShortSideBleed)
            : CGSize(width: CardRenderer.frontShortSideBleed, height: CardRenderer.frontLongSideBleed)
        let area = imageAreaSize(in: reference)
        if composedImage == nil { renderComposedImage(frameSize: area) }
        if subjectCutoutImage != nil && subjectCutoutComposedImage == nil {
            renderSubjectCutoutComposedImage(frameSize: area)
        }
    }

    private func renderedCutout(at size: CGSize) -> UIImage? {
        guard let cutout = subjectCutoutImage, let image, size.width > 0, size.height > 0 else { return nil }

        let imageSize = image.size
        guard imageSize.width > 0, imageSize.height > 0 else { return nil }
        let fillScale = max(size.width / imageSize.width, size.height / imageSize.height)
        let totalScale = fillScale * PhotoMosaic.effectiveImageScale(imageScale, canvas: size, imageSize: imageSize)
        let scaledWidth = imageSize.width * totalScale
        let scaledHeight = imageSize.height * totalScale

        // Identical drawRect math to rendered(at:)'s front layer — this is
        // what keeps the cutout pixel-aligned with the photo beneath it.
        let drawRect = CGRect(
            x: (size.width - scaledWidth) / 2 + imageOffset.width * size.width,
            y: (size.height - scaledHeight) / 2 + imageOffset.height * size.height,
            width: scaledWidth,
            height: scaledHeight
        )

        let format = UIGraphicsImageRendererFormat()
        format.opaque = false  // must keep alpha — everything outside the subject stays transparent
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { ctx in
            ctx.cgContext.clip(to: CGRect(origin: .zero, size: size))
            cutout.draw(in: drawRect)
        }
    }

    private func rendered(at size: CGSize) -> UIImage? {
        guard let image else { return nil }

        let imageSize = image.size
        let fillScale = max(size.width / imageSize.width, size.height / imageSize.height)
        let totalScale = fillScale * PhotoMosaic.effectiveImageScale(imageScale, canvas: size, imageSize: imageSize)

        let scaledWidth = imageSize.width * totalScale
        let scaledHeight = imageSize.height * totalScale

        // imageOffset is stored NORMALIZED (fraction of canvas width/height
        // dragged), not raw points — it has to be, since it's set from a
        // small live-editor-canvas DragGesture but consumed here at
        // whatever `size` this is being baked at (the live editor's own
        // small canvas for the live preview, or the full 2700x1800 print
        // canvas for the composedImage bake). Raw, unnormalized points
        // captured at editor scale would end up a negligible fraction of a
        // canvas ~8x larger. See TextOverlayStepView's matching drag/live
        // display code for the other half of this convention.
        let drawRect = CGRect(
            x: (size.width - scaledWidth) / 2 + imageOffset.width * size.width,
            y: (size.height - scaledHeight) / 2 + imageOffset.height * size.height,
            width: scaledWidth,
            height: scaledHeight
        )

        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { ctx in
            ctx.cgContext.clip(to: CGRect(origin: .zero, size: size))
            // Mosaic first: wherever the photo doesn't cover the canvas
            // (panned off an edge, or shrunk below the canvas), the gap is
            // filled with mirrored copies of the photo — each neighbor a
            // reflection of the one next to it, so seams are seamless. A solid
            // canvasBackgroundColor, when chosen, then paints OVER it. The
            // live editor (TextOverlayStepView) draws the identical tiles.
            for tile in PhotoMosaic.tiles(canvas: size, drawRect: drawRect) where !tile.isOrigin {
                ctx.cgContext.saveGState()
                ctx.cgContext.translateBy(x: tile.rect.midX, y: tile.rect.midY)
                ctx.cgContext.scaleBy(x: tile.flipX ? -1 : 1, y: tile.flipY ? -1 : 1)
                image.draw(in: CGRect(x: -tile.rect.width / 2, y: -tile.rect.height / 2, width: tile.rect.width, height: tile.rect.height))
                ctx.cgContext.restoreGState()
            }
            if canvasBackgroundColor != .transparent {
                UIColor(canvasBackgroundColor.color).setFill()
                ctx.fill(CGRect(origin: .zero, size: size))
            }
            image.draw(in: drawRect)
        }
    }
}


// MARK: - Photo mosaic  (fills canvas the photo doesn't cover)

/// When the photo is panned off an edge or shrunk below the canvas, the rest
/// of the canvas is a mosaic of mirrored copies of it: the tile to the right
/// is the photo flipped left/right, the tile above is it flipped up/down, and
/// so on, so every seam is a clean reflection. Shared by the live editor and
/// the baked render so they place tiles identically.
struct PhotoMosaic {
    struct Tile: Identifiable {
        let i: Int          // columns from the photo's own tile
        let j: Int          // rows from the photo's own tile
        let rect: CGRect
        var id: String { "\(i),\(j)" }
        var isOrigin: Bool { i == 0 && j == 0 }
        var flipX: Bool { abs(i) % 2 == 1 }
        var flipY: Bool { abs(j) % 2 == 1 }
    }

    /// Most tiles that may be on the canvas at once (counting partial ones).
    static let maxTiles = 12

    /// Every tile that touches `canvas`, given the photo's own rect `drawRect`.
    static func tiles(canvas: CGSize, drawRect r: CGRect) -> [Tile] {
        guard r.width > 0, r.height > 0, canvas.width > 0, canvas.height > 0 else { return [] }
        let iMin = Int((-r.maxX / r.width).rounded(.down)) + 1
        let iMax = Int(((canvas.width - r.minX) / r.width).rounded(.up)) - 1
        let jMin = Int((-r.maxY / r.height).rounded(.down)) + 1
        let jMax = Int(((canvas.height - r.minY) / r.height).rounded(.up)) - 1
        guard iMin <= iMax, jMin <= jMax else { return [] }
        var out: [Tile] = []
        for j in jMin...jMax {
            for i in iMin...iMax {
                out.append(Tile(i: i, j: j, rect: r.offsetBy(dx: CGFloat(i) * r.width, dy: CGFloat(j) * r.height)))
            }
        }
        return out
    }

    /// Smallest `imageScale` (1.0 = photo just fills the canvas) that keeps the
    /// tile count at or under `maxTiles` however the photo is panned.
    static func minImageScale(canvas: CGSize, imageSize: CGSize) -> CGFloat {
        guard canvas.width > 0, canvas.height > 0, imageSize.width > 0, imageSize.height > 0 else { return 1 }
        let fill = max(canvas.width / imageSize.width, canvas.height / imageSize.height)
        var best: CGFloat = 1
        var s: CGFloat = 1
        while s >= 0.1 {
            let tw = imageSize.width * fill * s
            let th = imageSize.height * fill * s
            // Worst case count over every pan position.
            let count = (Int((canvas.width / tw).rounded(.up)) + 1) * (Int((canvas.height / th).rounded(.up)) + 1)
            if count > maxTiles { break }
            best = s
            s -= 0.01
        }
        // The photo may shrink twice as far as the tile limit alone allows.
        return max(0.1, best * shrinkAllowance)
    }

    /// How much further than the `maxTiles` limit the photo may shrink
    /// (0.5 = twice as far).
    static let shrinkAllowance: CGFloat = 0.5

    static func effectiveImageScale(_ scale: CGFloat, canvas: CGSize, imageSize: CGSize) -> CGFloat {
        max(scale, minImageScale(canvas: canvas, imageSize: imageSize))
    }
}
