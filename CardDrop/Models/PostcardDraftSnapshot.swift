import SwiftUI

// MARK: - QR overlay snapshot

struct EmojiGroupSnapshot: Codable {
    struct Item: Codable {
        var emoji: String
        var offX, offY: Double
        var size: Double
        var rotation: Double
    }
    var id: UUID
    var centerX, centerY: Double
    var scale: Double
    var items: [Item]
    var kind: String?          // Optional for backward-compatible decode

    init(_ group: EmojiGroup) {
        id      = group.id
        centerX = group.center.x
        centerY = group.center.y
        scale   = group.scale
        kind    = group.kind.rawValue
        items   = group.items.map {
            Item(emoji: $0.emoji, offX: $0.offset.x, offY: $0.offset.y, size: $0.size, rotation: $0.rotation)
        }
    }

    var toEmojiGroup: EmojiGroup {
        EmojiGroup(
            id: id,
            items: items.map {
                EmojiItem(emoji: $0.emoji, offset: CGPoint(x: $0.offX, y: $0.offY),
                          size: $0.size, rotation: $0.rotation)
            },
            center: CGPoint(x: centerX, y: centerY),
            scale: scale,
            kind: EmojiWandMode(rawValue: kind ?? "") ?? .single)
    }
}

struct QROverlaySnapshot: Codable {
    var id: UUID
    var content: String
    var userInputText: String
    var posX, posY: Double

    init(_ overlay: QROverlay) {
        id             = overlay.id
        content        = overlay.content
        userInputText  = overlay.userInputText
        posX           = overlay.normalizedPosition.x
        posY           = overlay.normalizedPosition.y
    }

    var toQROverlay: QROverlay {
        var o = QROverlay()
        o.id                 = id
        o.content            = content
        o.userInputText      = userInputText
        o.normalizedPosition = CGPoint(x: posX, y: posY)
        return o
    }
}

// MARK: - Text overlay snapshot (Codable substitute for TextOverlay)

struct TextOverlaySnapshot: Codable {
    var id: UUID
    var text: String
    var posX, posY: Double
    var normalizedWidth: Double
    var fontName: String
    var fontSize: Double
    var canvasWidth: Double            // 0 = legacy draft; scale skipped on restore
    var textR, textG, textB, textA: Double
    var bgStyleRaw: String
    var bgR, bgG, bgB, bgA: Double
    var tailFlippedH: Bool             // false=left, true=right
    var tailFlippedV: Bool
    var rotation: Double
    var isBold:   Bool
    var isItalic: Bool
    var borderEnabled: Bool?       // Optional for backward-compatible decode
    var haloColorRaw: String?      // Legacy (old halo swatch); decoded only, no longer written
    var haloEnabled: Bool?         // Optional for backward-compatible decode
    var haloChoiceRaw: String?     // Optional for backward-compatible decode
    var borderUsesFontColor: Bool? // Optional for backward-compatible decode
    var widthAutoFit: Bool?        // Optional for backward-compatible decode
    var widthSetByHand: Bool?      // Optional for backward-compatible decode (nil = not set by hand)
    var arc: Double?               // Optional for backward-compatible decode
    var spacing: Double?           // Optional for backward-compatible decode (nil = 0)
    var lineSpacing: Double?       // Optional for backward-compatible decode (nil = default)
    var alignmentRaw: String?      // Optional for backward-compatible decode (nil = center)

    init(_ overlay: TextOverlay) {
        id            = overlay.id
        text          = overlay.text
        posX          = overlay.normalizedPosition.x
        posY          = overlay.normalizedPosition.y
        normalizedWidth = Double(overlay.normalizedWidth)
        fontName      = overlay.fontName
        fontSize      = Double(overlay.fontSize)
        canvasWidth   = Double(overlay.canvasWidth)
        bgStyleRaw    = overlay.bgStyle.rawValue
        tailFlippedH  = overlay.tailHPosition == .right
        tailFlippedV  = overlay.tailFlippedV
        rotation      = overlay.rotation
        isBold        = overlay.isBold
        isItalic      = overlay.isItalic
        borderEnabled = overlay.borderEnabled
        haloEnabled   = overlay.haloEnabled
        haloChoiceRaw = overlay.haloChoice.rawValue
        borderUsesFontColor = overlay.borderUsesFontColor
        widthAutoFit  = overlay.widthAutoFit
        widthSetByHand = overlay.widthSetByHand
        arc           = overlay.arc
        spacing       = overlay.spacing
        lineSpacing   = overlay.lineSpacing
        alignmentRaw  = overlay.alignment.rawValue

        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(overlay.textColor).getRed(&r, green: &g, blue: &b, alpha: &a)
        textR = Double(r); textG = Double(g); textB = Double(b); textA = Double(a)

        UIColor(overlay.bgColor).getRed(&r, green: &g, blue: &b, alpha: &a)
        bgR = Double(r); bgG = Double(g); bgB = Double(b); bgA = Double(a)
    }

    var toTextOverlay: TextOverlay {
        var o = TextOverlay(at: CGPoint(x: posX, y: posY))
        o.text             = text
        o.normalizedWidth  = CGFloat(normalizedWidth)
        o.fontName         = fontName
        o.fontSize         = CGFloat(fontSize)
        o.canvasWidth      = CGFloat(canvasWidth)
        o.textColor        = Color(red: textR, green: textG, blue: textB, opacity: textA)
        o.bgStyle          = TextBgStyle(rawValue: bgStyleRaw) ?? .none
        o.bgColor          = Color(red: bgR, green: bgG, blue: bgB, opacity: bgA)
        o.tailHPosition    = tailFlippedH ? .right : .left
        o.tailFlippedV     = tailFlippedV
        o.rotation         = rotation
        o.isBold           = isBold
        o.isItalic         = isItalic
        o.borderEnabled    = borderEnabled ?? true
        o.borderUsesFontColor = borderUsesFontColor ?? false
        // Older drafts stored a halo swatch instead: any real color -> on,
        // none/transparent/absent -> off.
        o.haloEnabled      = haloEnabled ?? (haloColorRaw.map { $0 != "transparent" } ?? false)
        o.haloChoice       = haloChoiceRaw.flatMap { TextOverlay.HaloChoice(rawValue: $0) } ?? .auto
        o.widthAutoFit     = widthAutoFit ?? false
        o.widthSetByHand   = widthSetByHand ?? false
        o.arc              = arc ?? 0
        o.spacing          = spacing ?? 0
        o.lineSpacing      = lineSpacing ?? TextOverlay.defaultLineSpacing
        o.alignment        = CaptionAlignment(rawValue: alignmentRaw ?? "") ?? .center
        return o
    }
}

// MARK: - Burst caption overlay snapshot

struct BurstCaptionOverlaySnapshot: Codable {
    var id: UUID
    var text: String
    var presetID: String
    var posX, posY: Double
    var normalizedHeight: Double
    var canvasHeight: Double
    var rotation: Double

    init(_ overlay: BurstCaptionOverlay) {
        id              = overlay.id
        text            = overlay.text
        presetID        = overlay.presetID
        posX            = overlay.normalizedPosition.x
        posY            = overlay.normalizedPosition.y
        normalizedHeight = Double(overlay.normalizedHeight)
        canvasHeight    = Double(overlay.canvasHeight)
        rotation        = overlay.rotation
    }

    var toBurstCaptionOverlay: BurstCaptionOverlay {
        var o = BurstCaptionOverlay(presetID: presetID, canvasHeight: CGFloat(canvasHeight))
        o.id                = id
        o.text              = text
        o.normalizedPosition = CGPoint(x: posX, y: posY)
        o.normalizedHeight  = CGFloat(normalizedHeight)
        o.rotation          = rotation
        return o
    }
}

// MARK: - Greetings overlay snapshot

struct GreetingsOverlaySnapshot: Codable {
    var id: UUID
    var word: String
    var presetID: String
    var fixedPositionRaw: String?    // Optional for backward-compatible decode
    var backgroundOpacity: Double?   // Optional for backward-compatible decode
    var scriptText: String?          // Optional for backward-compatible decode
    var badgeColorChoiceRaw: String?    // Optional for backward-compatible decode
    var scriptColorChoiceRaw: String?   // Optional for backward-compatible decode
    var haloEnabled: Bool?               // Optional for backward-compatible decode
    var haloChoiceRaw: String?           // Optional for backward-compatible decode; nil = auto
    var scriptCustomColorRGB: [Double]?  // Optional for backward-compatible decode; nil = none
    var customColorRGB: [Double]?        // Optional for backward-compatible decode
    var customDropRaw: String?           // Optional for backward-compatible decode
    var scriptSizePt: Double?            // Optional for backward-compatible decode; nil = untouched
    var bigWordHeightInches: Double?     // Optional for backward-compatible decode; nil = untouched
    var scriptOffsetX: Double?           // Optional for backward-compatible decode; nil = 0
    var scriptOffsetY: Double?
    var bigWordOffsetX: Double?
    var bigWordOffsetY: Double?
    var groupOffsetX: Double?            // nil = 0
    var groupOffsetY: Double?
    var bannerIsLegacy: Bool?            // nil = saved before the size sliders existed, so keep its old banner size

    init(_ overlay: GreetingsOverlay) {
        id                   = overlay.id
        word                 = overlay.word
        presetID             = overlay.presetID
        fixedPositionRaw     = overlay.fixedPosition.rawValue
        backgroundOpacity    = Double(overlay.backgroundOpacity)
        scriptText           = overlay.scriptText
        badgeColorChoiceRaw  = overlay.badgeColorChoice.rawValue
        scriptColorChoiceRaw = overlay.scriptColorChoice?.rawValue
        haloEnabled          = overlay.haloEnabled
        haloChoiceRaw        = overlay.haloChoice.rawValue
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(overlay.customColor).getRed(&r, green: &g, blue: &b, alpha: &a)
        customColorRGB       = [Double(r), Double(g), Double(b)]
        customDropRaw        = overlay.customDrop?.rawValue
        if let sc = overlay.scriptCustomColor {
            var sr: CGFloat = 0, sg: CGFloat = 0, sb: CGFloat = 0, sa: CGFloat = 0
            UIColor(sc).getRed(&sr, green: &sg, blue: &sb, alpha: &sa)
            scriptCustomColorRGB = [Double(sr), Double(sg), Double(sb)]
        } else { scriptCustomColorRGB = nil }
        scriptSizePt         = overlay.scriptSizePt.map { Double($0) }
        bigWordHeightInches  = overlay.bigWordHeightInches.map { Double($0) }
        bannerIsLegacy       = overlay.bannerIsLegacy
        scriptOffsetX        = Double(overlay.scriptOffset.width)
        scriptOffsetY        = Double(overlay.scriptOffset.height)
        bigWordOffsetX       = Double(overlay.bigWordOffset.width)
        bigWordOffsetY       = Double(overlay.bigWordOffset.height)
        groupOffsetX         = Double(overlay.groupOffset.width)
        groupOffsetY         = Double(overlay.groupOffset.height)
    }

    var toGreetingsOverlay: GreetingsOverlay {
        var o = GreetingsOverlay(presetID: presetID)
        o.id                = id
        o.word              = word
        // "tiltFill" was the removed Corner position: it opens as Tilt.
        o.fixedPosition     = fixedPositionRaw == "tiltFill" ? .left : (fixedPositionRaw.flatMap { GreetingsFixedPosition(rawValue: $0) } ?? .center)
        o.backgroundOpacity = backgroundOpacity.map { CGFloat($0) } ?? 1.0
        o.scriptText        = scriptText ?? "greetings from"
        o.badgeColorChoice  = badgeColorChoiceRaw.flatMap { GreetingsBadgeColor(rawValue: $0) } ?? .blue
        o.scriptColorChoice = scriptColorChoiceRaw.flatMap { GreetingsScriptColor(rawValue: $0) } ?? .yellow
        o.haloEnabled       = haloEnabled ?? false
        o.haloChoice        = haloChoiceRaw.flatMap { TextOverlay.HaloChoice(rawValue: $0) } ?? .auto
        if let c = customColorRGB, c.count == 3 { o.customColor = Color(red: c[0], green: c[1], blue: c[2]) }
        if let c = scriptCustomColorRGB, c.count == 3 { o.scriptCustomColor = Color(red: c[0], green: c[1], blue: c[2]) }
        o.customDrop = customDropRaw.flatMap { GreetingsDropChoice(rawValue: $0) }
        o.scriptSizePt = scriptSizePt.map { CGFloat($0) }
        o.bigWordHeightInches = bigWordHeightInches.map { CGFloat($0) }
        o.bannerIsLegacy = bannerIsLegacy ?? true
        o.scriptOffset = CGSize(width: CGFloat(scriptOffsetX ?? 0), height: CGFloat(scriptOffsetY ?? 0))
        o.bigWordOffset = CGSize(width: CGFloat(bigWordOffsetX ?? 0), height: CGFloat(bigWordOffsetY ?? 0))
        o.groupOffset = CGSize(width: CGFloat(groupOffsetX ?? 0), height: CGFloat(groupOffsetY ?? 0))
        return o
    }
}

// MARK: - Card status

enum CardStatus: String, Codable {
    case unsent
    case sent
}

// MARK: - Postcard draft snapshot

struct PostcardDraftSnapshot: Identifiable, Codable {
    var id: UUID
    var title: String
    var createdAt: Date
    var lastModified: Date
    var currentStep: Int
    var status: CardStatus

    // Canvas
    var decorativePresetID: String
    var orientationIsLandscape: Bool
    var imageScale: Double
    var imageOffsetWidth: Double
    var imageOffsetHeight: Double
    var filterRawValue: String
    var borderStyle: String
    var canvasBackgroundColorRaw: String?  // Optional for backward-compatible decode
    var messageFontRaw: String?            // Optional for backward-compatible decode
    var messageFontScale: Double?          // Optional for backward-compatible decode; nil = saved at the old (smaller) size
    var borderText: String
    var borderFontName: String
    var borderTextR, borderTextG, borderTextB: Double

    // Text overlays
    var textOverlays: [TextOverlaySnapshot]
    var burstOverlays: [BurstCaptionOverlaySnapshot]?   // Optional for backward-compatible decode
    var greetingsOverlays: [GreetingsOverlaySnapshot]?  // Optional for backward-compatible decode
    var qrOverlays: [QROverlaySnapshot]
    var emojiGroups: [EmojiGroupSnapshot]?              // Optional for backward-compatible decode

    // Back of card
    var message: String
    var senderNickname: String?    // Optional for backward-compatible decode
    var recipientNickname: String? // Optional for backward-compatible decode
    var senderName: String
    var senderStreet: String
    var senderCity: String
    var senderState: String
    var senderZip: String
    var senderCountry: String
    var recipientName: String
    var recipientStreet: String
    var recipientCity: String
    var recipientState: String
    var recipientZip: String
    var recipientCountry: String
    var senderEmail: String
    var senderPhone: String
    var recipientEmail: String
    var recipientPhone: String
    var includeQRCode: Bool
    var qrCodeContent: String
    var includeBackMessageQR: Bool
    var backMessageQRContent: String

    // Digital-only cardback ink-free-zone content — all optional for
    // backward-compatible decode of snapshots saved before this feature.
    var greetingId: UUID?
    var greetingSalutation: String?
    var greetingClosing: String?
    var phraseCategory: String?
    var phraseId: UUID?
    var phraseText: String?

    // Supabase card identity — matches draft.cardID, persisted so it survives app restarts
    var cardID: UUID?   // Optional for backward-compatible decode of older snapshots

    // Whether image files exist on disk for this draft
    var hasOriginalImage: Bool
    var hasComposedImage: Bool
    // "Put subject in front" — whether a cutout image exists on disk for
    // this draft. Optional for backward-compatible decode of snapshots
    // saved before this feature existed.
    var hasSubjectCutoutImage: Bool?

    // MARK: Build from live draft

    init(draft: PostcardDraft, currentStep: Int, status: CardStatus = .unsent,
         existingID: UUID? = nil, existingCreatedAt: Date? = nil) {
        id           = existingID ?? UUID()
        createdAt    = existingCreatedAt ?? Date()
        lastModified = Date()
        self.currentStep = currentStep
        self.status  = status

        title = draft.recipientName.isEmpty ? "Unsent" : "To \(draft.recipientName)"

        decorativePresetID = draft.decorativePresetID
        orientationIsLandscape = draft.orientation == .landscape
        imageScale             = Double(draft.imageScale)
        imageOffsetWidth       = Double(draft.imageOffset.width)
        imageOffsetHeight      = Double(draft.imageOffset.height)
        filterRawValue         = draft.filter.rawValue
        borderStyle    = draft.border.rawValue
        canvasBackgroundColorRaw = draft.canvasBackgroundColor.rawValue
        messageFontRaw = draft.messageFont.rawValue
        messageFontScale = Double(draft.messageFontScale)
        borderText     = draft.borderText
        borderFontName = draft.borderFontName
        var bR: CGFloat = 0, bG: CGFloat = 0, bB: CGFloat = 0, bA: CGFloat = 0
        UIColor(draft.borderTextColor).getRed(&bR, green: &bG, blue: &bB, alpha: &bA)
        borderTextR = Double(bR); borderTextG = Double(bG); borderTextB = Double(bB)
        textOverlays           = draft.textOverlays.map { TextOverlaySnapshot($0) }
        burstOverlays          = draft.burstOverlays.map { BurstCaptionOverlaySnapshot($0) }
        greetingsOverlays      = draft.greetingsOverlays.map { GreetingsOverlaySnapshot($0) }
        qrOverlays             = draft.qrOverlays.map { QROverlaySnapshot($0) }
        emojiGroups            = draft.emojiGroups.map { EmojiGroupSnapshot($0) }

        message          = draft.message
        senderNickname   = draft.senderNickname
        recipientNickname = draft.recipientNickname
        senderName       = draft.senderName
        senderStreet     = draft.senderStreet
        senderCity       = draft.senderCity
        senderState      = draft.senderState
        senderZip        = draft.senderZip
        senderCountry    = draft.senderCountry
        senderEmail      = draft.senderEmail
        senderPhone      = draft.senderPhone
        recipientName    = draft.recipientName
        recipientStreet  = draft.recipientStreet
        recipientCity    = draft.recipientCity
        recipientState   = draft.recipientState
        recipientZip     = draft.recipientZip
        recipientCountry = draft.recipientCountry
        recipientEmail   = draft.recipientEmail
        recipientPhone   = draft.recipientPhone
        includeQRCode         = draft.includeQRCode
        qrCodeContent         = draft.qrCodeContent
        includeBackMessageQR  = draft.includeBackMessageQR
        backMessageQRContent  = draft.backMessageQRContent

        greetingId         = draft.greetingId
        greetingSalutation = draft.greetingSalutation
        greetingClosing    = draft.greetingClosing
        phraseCategory     = draft.phraseCategory
        phraseId           = draft.phraseId
        phraseText         = draft.phraseText

        cardID = draft.cardID

        hasOriginalImage = draft.image != nil
        hasComposedImage = draft.composedImage != nil
        hasSubjectCutoutImage = draft.subjectCutoutImage != nil
    }

    // MARK: Restore to live draft

    func toPostcardDraft(originalImage: UIImage?, composedImage: UIImage?, subjectCutoutImage: UIImage? = nil) -> PostcardDraft {
        let d = PostcardDraft()
        d.cardID         = cardID ?? UUID()
        d.image          = originalImage
        d.composedImage  = composedImage
        // Set AFTER d.image — assigning d.image above clears
        // subjectCutoutImage/subjectCutoutComposedImage via its own didSet
        // (see PostcardDraft), so this must come after or it'd be wiped
        // right back out.
        d.subjectCutoutImage = subjectCutoutImage
        d.orientation    = orientationIsLandscape ? .landscape : .portrait
        d.imageScale     = CGFloat(imageScale)
        d.imageOffset    = CGSize(width: imageOffsetWidth, height: imageOffsetHeight)
        d.filter         = PostcardFilter(rawValue: filterRawValue) ?? .none
        d.decorativePresetID = decorativePresetID
        d.border          = PostcardBorder(rawValue: borderStyle) ?? .fullBleed
        d.canvasBackgroundColor = CanvasBackgroundColor(rawValue: canvasBackgroundColorRaw ?? "") ?? .white
        d.messageFont = CardbackMessageFont(rawValue: messageFontRaw ?? "") ?? .print
        // Drafts saved before the slider existed keep the smaller size they were written at.
        d.messageFontScale = messageFontScale.map { CGFloat($0) } ?? MessagePolygon.scaleLegacy
        d.borderText      = borderText
        d.borderFontName  = borderFontName
        d.borderTextColor = Color(red: borderTextR, green: borderTextG, blue: borderTextB)
        d.textOverlays      = textOverlays.map { $0.toTextOverlay }
        d.burstOverlays     = (burstOverlays ?? []).map { $0.toBurstCaptionOverlay }
        d.greetingsOverlays = (greetingsOverlays ?? []).map { $0.toGreetingsOverlay }
        d.qrOverlays        = qrOverlays.map { $0.toQROverlay }
        d.emojiGroups       = (emojiGroups ?? []).map { $0.toEmojiGroup }
        d.message          = message
        d.senderNickname    = senderNickname ?? ""
        d.recipientNickname = recipientNickname ?? ""
        let sp = senderName.components(separatedBy: " ").filter { !$0.isEmpty }
        d.senderFirstName  = sp.first ?? ""
        d.senderLastName   = sp.dropFirst().joined(separator: " ")
        d.senderStreet     = senderStreet
        d.senderCity       = senderCity
        d.senderState      = senderState
        d.senderZip        = senderZip
        d.senderCountry    = senderCountry
        d.senderEmail      = senderEmail
        d.senderPhone      = senderPhone
        let rp = recipientName.components(separatedBy: " ").filter { !$0.isEmpty }
        d.recipientFirstName = rp.first ?? ""
        d.recipientLastName  = rp.dropFirst().joined(separator: " ")
        d.recipientStreet  = recipientStreet
        d.recipientCity    = recipientCity
        d.recipientState   = recipientState
        d.recipientZip     = recipientZip
        d.recipientCountry = recipientCountry
        d.recipientEmail   = recipientEmail
        d.recipientPhone   = recipientPhone
        d.includeQRCode         = includeQRCode
        d.qrCodeContent         = qrCodeContent
        d.includeBackMessageQR  = includeBackMessageQR
        d.backMessageQRContent  = backMessageQRContent

        d.greetingId         = greetingId
        d.greetingSalutation = greetingSalutation ?? ""
        d.greetingClosing    = greetingClosing ?? ""
        d.phraseCategory     = phraseCategory ?? "All"
        d.phraseId           = phraseId
        d.phraseText         = phraseText ?? ""

        return d
    }

    // Human-readable step name for the draft list
    var stepLabel: String {
        switch currentStep {
        case 0:  return "Choosing photo"
        case 1:  return "Styling it"
        case 2:  return "Writing card"
        case 3:  return "Invisible Ink"
        case 4:  return "Ready to send"
        default: return "In progress"
        }
    }
}
