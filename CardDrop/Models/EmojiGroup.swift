import SwiftUI
import Combine
import UIKit

// MARK: - Emoji wand: tuning
//
// Everything to adjust by trial and error lives here, in one place.
// All distances/sizes are fractions of the CANVAS WIDTH (so the editor, the
// preview and the print bake agree).

enum EmojiWandConfig {
    // Single mode. Each placed emoji gets a random tilt of up to this many
    // degrees either way (less than rain/bubbles, which use rotationJitterDegrees).
    static let singleTiltDegrees: Double = 6
    static let defaultSingleSize: CGFloat = 0.14
    static let singleSizeRange: ClosedRange<CGFloat> = 0.05...0.40

    // Rain and bubbles: spread across the whole image. Kept sparse. Drops are
    // placed one per column across the width, at random heights. Rain is
    // smallest at the top and biggest at the bottom; bubbles are smallest at
    // the bottom and biggest at the top. The size range runs from
    // the small end to the big end, then each drop varies by the jitter so
    // it isn't uniform.
    static let rainCount = 15
    static let rainSizeRange: ClosedRange<CGFloat> = 0.09...0.19   // original values (0.10...0.21 tried 3Dec26, reverted; 0.24 was too big); fractions of card width, same on iPhone and iPad
    static let rainSizeJitter: ClosedRange<CGFloat> = 0.85...1.15
    // Rain/bubble emoji never touch when first made: each pair keeps this
    // multiple of their average size between centers (1 = just touching).
    static let rainMinGap: CGFloat = 1.1
    // Keep drops this fraction in from every edge.
    static let rainEdgeMargin: CGFloat = 0.04

    // Random tilt (±degrees) so a group doesn't look stamped.
    static let rotationJitterDegrees: Double = 12

    // Safety cap on emoji in one group (memory + print time).
    static let maxItemsPerGroup = 120

    // Rain / bubble squeeze: the closest two emoji may get, as a fraction of
    // their average size (never closer than they started).
    static let squeezeGap: CGFloat = 0.8

    // Whole-group resize limits.
    static let groupScaleRange: ClosedRange<CGFloat> = 0.3...4.0

    // A touch that moves less than this many points is a tap.
    static let tapMovementThreshold: CGFloat = 8
}

// MARK: - Curated emoji list (edit freely; each must be unique)

enum EmojiCatalog {
    // Picker tiles that stand for a GROUP of emoji: every emoji made with one
    // (each rain/bubble drop, each single tap) takes a random member. The tile
    // shows `label`.
    static let mixedHeartsChoice = "mixed-hearts"
    static let loveFacesChoice   = "love-faces"
    static let sportsBallsChoice = "sports-balls"
    static let catsDogsChoice    = "cats-dogs"

    private static let groups: [String: (label: String, members: [String])] = [
        mixedHeartsChoice: ("🧡💙💜", ["❤️", "🧡", "💛", "💚", "💙", "💜", "🩷"]),
        loveFacesChoice:   ("😘🥰😍", ["😘", "🥰", "😍"]),
        sportsBallsChoice: ("🏀⚽️🏈", ["🏀", "⚽️", "🏈", "⚾️"]),
        catsDogsChoice:    ("🐱🐶", ["🐱", "🐶"]),
    ]

    // The small preview shown on a group's tile; nil for an ordinary emoji.
    static func groupTileLabel(_ choice: String) -> String? { groups[choice]?.label }

    // The emoji to actually draw for a picker choice.
    static func resolve(_ choice: String) -> String {
        guard let members = groups[choice]?.members else { return choice }
        return members.randomElement() ?? choice
    }

    // Picker order, left to right across the two rows (edit freely; every
    // entry must be unique).
    static let all: [String] = [
        "❤️", "🙂", "😘", "🥰", "😍",
        loveFacesChoice,
        "💋", "😡", "🤪", "🙄", "😋", "😎", "🤓", "🥵", "🥶", "🤢", "🤮", "🤕", "🫣",
        "🎈", "💩",
        mixedHeartsChoice,
        "🕷️", "🐞", "🌼", "🔥", "💧", "🩸",
        "✨", "⭐️",
        sportsBallsChoice,
        "🏀", "⚽️", "🏈", "⚾️", "🎾", "🎱",
        // Animals, then the cats-and-dogs tile
        "🐱", "🐶", "🐰", "🐹", "🦊", "🐼", "🐷", "🐮", "🦄", "🦁",
        catsDogsChoice,
    ]
}

// MARK: - Model

enum EmojiWandMode: String, CaseIterable {
    case single = "Single"
    case rain   = "Rain"      // falls down: small at the top, bigger toward the bottom
    case bubble = "Bubble"    // rises: small at the bottom, bigger toward the top
}

struct EmojiItem: Equatable {
    var emoji: String
    // From the group's center, in canvas WIDTHS (both axes), at group scale 1.
    var offset: CGPoint
    // Fraction of canvas width, at group scale 1.
    var size: CGFloat
    var rotation: Double      // degrees
}

// One tap, rain or bubbles: selected, moved, resized and deleted as a
// single object. The individual emoji inside are never separately selectable.
struct EmojiGroup: Identifiable, Equatable {
    let id: UUID
    var items: [EmojiItem]
    var center: CGPoint       // normalized (0-1) in the canvas
    var scale: CGFloat
    // How it was made. Any number of .single groups; at most ONE rain or bubble
    // group on a card (a new one replaces it, rain and bubble being either/or).
    var kind: EmojiWandMode

    init(id: UUID = UUID(), items: [EmojiItem], center: CGPoint, scale: CGFloat = 1, kind: EmojiWandMode = .single) {
        self.id = id
        self.items = items
        self.center = center
        self.scale = scale
        self.kind = kind
    }

    static func single(emoji: String, at point: CGPoint, canvas: CGSize, size: CGFloat) -> EmojiGroup {
        EmojiGroup(
            items: [EmojiItem(emoji: emoji, offset: .zero, size: size,
                              rotation: Double.random(in: -EmojiWandConfig.singleTiltDegrees...EmojiWandConfig.singleTiltDegrees))],
            center: CGPoint(x: point.x / canvas.width, y: point.y / canvas.height))
    }

    // Where each emoji sits, in canvas points (same order as `items`).
    // `extraScale` / `shift` are the live (uncommitted) pinch and drag.
    //
    // Single: the whole thing scales (positions and size), as one emoji.
    // Rain / bubble: stretching changes only the DISPERSION, never the emoji
    // size. When squeezing together, any two emoji stop at a minimum gap (so
    // it never becomes a pile), but a stopped one doesn't hold the others
    // back; they keep closing in on everything that still has room.
    func layout(canvas: CGSize, extraScale: CGFloat = 1, shift: CGSize = .zero) -> [(position: CGPoint, size: CGFloat)] {
        let w = canvas.width
        let s = scale * extraScale
        let origin = CGPoint(x: center.x * canvas.width + shift.width,
                             y: center.y * canvas.height + shift.height)
        var points = items.map {
            CGPoint(x: origin.x + $0.offset.x * w * s, y: origin.y + $0.offset.y * w * s)
        }
        if kind == .single {
            return zip(points, items).map { ($0, $1.size * w * s) }
        }
        let sizes = items.map { $0.size * w }

        if s < 1 && items.count > 1 {
            // Closest each pair may get: the smaller of how close they started
            // and a fraction of their sizes, so squeezing never overlaps them
            // more than they already were.
            let n = items.count
            var gate = [[CGFloat]](repeating: [CGFloat](repeating: 0, count: n), count: n)
            for i in 0..<n {
                for j in (i + 1)..<n {
                    let original = hypot(items[i].offset.x - items[j].offset.x,
                                         items[i].offset.y - items[j].offset.y) * w
                    gate[i][j] = min(original, EmojiWandConfig.squeezeGap * (sizes[i] + sizes[j]) / 2)
                }
            }
            for _ in 0..<8 {
                for i in 0..<n {
                    for j in (i + 1)..<n {
                        let dx = points[i].x - points[j].x, dy = points[i].y - points[j].y
                        let d = hypot(dx, dy)
                        guard d < gate[i][j], d > 0.001 else { continue }
                        let push = (gate[i][j] - d) / 2
                        let ux = dx / d, uy = dy / d
                        points[i].x += ux * push; points[i].y += uy * push
                        points[j].x -= ux * push; points[j].y -= uy * push
                    }
                }
            }
        }
        return zip(points, sizes).map { ($0, $1) }
    }

    func bounds(canvas: CGSize, extraScale: CGFloat = 1, shift: CGSize = .zero) -> CGRect {
        var rect = CGRect.null
        for placed in layout(canvas: canvas, extraScale: extraScale, shift: shift) {
            let s = placed.size
            rect = rect.union(CGRect(x: placed.position.x - s / 2, y: placed.position.y - s / 2, width: s, height: s))
        }
        return rect
    }

    // MARK: Safe zone (single emoji only; rain and bubbles run free to the edge)

    /// 0.5in from the card edge, in this canvas's points (same rule as captions); with a Classic
    /// border, the shared safe-zone share of the photo (PostcardDraft.classicSafeZoneFraction)'s width (the border already clears the card edge).
    static func safeRect(canvas: CGSize, classicBorder: Bool = false) -> CGRect {
        let reference: CGFloat = canvas.width >= canvas.height ? 2775 : 1875
        let inset = classicBorder ? PostcardDraft.classicSafeZoneFraction * canvas.width : 150 * canvas.width / reference
        return CGRect(x: inset, y: inset, width: canvas.width - 2 * inset, height: canvas.height - 2 * inset)
    }

    /// A move of `translation` limited so a single emoji stays inside the safe zone.
    func clampedMove(_ translation: CGSize, canvas: CGSize, classicBorder: Bool = false) -> CGSize {
        guard kind == .single else { return translation }
        let b = bounds(canvas: canvas), r = Self.safeRect(canvas: canvas, classicBorder: classicBorder)
        func limit(_ v: CGFloat, _ lo: CGFloat, _ hi: CGFloat) -> CGFloat { lo <= hi ? min(max(v, lo), hi) : 0 }
        return CGSize(width: limit(translation.width, r.minX - b.minX, r.maxX - b.maxX),
                      height: limit(translation.height, r.minY - b.minY, r.maxY - b.maxY))
    }

    /// A pinch factor limited so a single emoji stays inside the safe zone.
    /// Shrinking is always allowed.
    func clampedStretch(_ factor: CGFloat, canvas: CGSize, classicBorder: Bool = false) -> CGFloat {
        guard kind == .single, factor > 1 else { return factor }
        let r = Self.safeRect(canvas: canvas, classicBorder: classicBorder)
        func fits(_ f: CGFloat) -> Bool { r.contains(bounds(canvas: canvas, extraScale: f)) }
        if fits(factor) { return factor }
        guard fits(1) else { return 1 }
        var lo: CGFloat = 1, hi = factor
        for _ in 0..<14 {
            let mid = (lo + hi) / 2
            if fits(mid) { lo = mid } else { hi = mid }
        }
        return lo
    }

    // True when `point` lands on one of the group's emoji (not just inside
    // its bounding box — a thin stroke has a huge, mostly empty box).
    func hit(at point: CGPoint, canvas: CGSize) -> Bool {
        layout(canvas: canvas).contains { placed in
            let r = max(placed.size * 0.6, 14)
            return hypot(placed.position.x - point.x, placed.position.y - point.y) <= r
        }
    }
}

// MARK: - Live state of the wand (panel + canvas share it)

final class EmojiWandState: ObservableObject {
    @Published var isActive = false
    @Published var mode: EmojiWandMode = .single
    @Published var emoji: String = EmojiCatalog.all.first ?? "🎉"
    @Published var singleSize: CGFloat = EmojiWandConfig.defaultSingleSize
    @Published var selectedID: UUID?
    // The stroke being drawn right now (not yet in the draft).
    @Published var liveGroup: EmojiGroup?
    // Live drag / pinch of the selected group.
    @Published var moveOffset: CGSize = .zero
    @Published var liveScale: CGFloat = 1

    func finish() {
        isActive = false
        selectedID = nil
        liveGroup = nil
        moveOffset = .zero
        liveScale = 1
    }
}

// MARK: - Touch -> group

// Builds the rain or bubbles group for one touch. The random choices are made
// once, so the live preview never flickers. Works in canvas points. (Single
// emoji are placed directly by the wand layer.)
final class EmojiStrokeBuilder {
    private struct Placed { var emoji: String; var p: CGPoint; var size: CGFloat; var rotation: Double }

    private let mode: EmojiWandMode
    private let emoji: String
    private let canvas: CGSize
    private let groupID = UUID()
    private var placed: [Placed] = []

    init(mode: EmojiWandMode, emoji: String, canvas: CGSize) {
        self.mode = mode
        self.emoji = emoji
        self.canvas = canvas
    }

    func begin(at p: CGPoint) {   // the touch point isn't used: rain and bubbles fill the image
        switch mode {
        case .single:        break
        case .rain, .bubble: spawnRain()
        }
    }

    var group: EmojiGroup? {
        guard !placed.isEmpty else { return nil }
        let w = canvas.width, h = canvas.height
        var rect = CGRect.null
        for item in placed {
            let s = item.size * w
            rect = rect.union(CGRect(x: item.p.x - s / 2, y: item.p.y - s / 2, width: s, height: s))
        }
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let items = placed.map {
            EmojiItem(emoji: $0.emoji,
                      offset: CGPoint(x: ($0.p.x - c.x) / w, y: ($0.p.y - c.y) / w),
                      size: $0.size,
                      rotation: $0.rotation)
        }
        return EmojiGroup(id: groupID, items: items, center: CGPoint(x: c.x / w, y: c.y / h), kind: mode)
    }

    // MARK: Helpers

    private func randomTilt() -> Double {
        Double.random(in: -EmojiWandConfig.rotationJitterDegrees...EmojiWandConfig.rotationJitterDegrees)
    }

    private func stamp(at p: CGPoint, size: CGFloat) {
        guard placed.count < EmojiWandConfig.maxItemsPerGroup else { return }
        placed.append(Placed(emoji: EmojiCatalog.resolve(emoji), p: p, size: size, rotation: randomTilt()))
    }

    // Rain or bubbles across the whole image: one per column across the
    // width, at a random height, sized by height (rain: bigger toward the
    // bottom; bubbles: bigger toward the top) with some variation. No two
    // touch: a candidate that would overlap one already placed is moved and
    // tried again (first within its own column, then anywhere across the
    // width); if nothing fits, the roomiest try is kept.
    private func spawnRain() {
        let w = canvas.width, h = canvas.height
        let n = EmojiWandConfig.rainCount
        let margin = EmojiWandConfig.rainEdgeMargin
        let range = EmojiWandConfig.rainSizeRange
        let tries = 60

        for i in 0..<n {
            var best: (p: CGPoint, size: CGFloat, room: CGFloat)?
            for attempt in 0..<tries {
                let x: CGFloat = attempt < tries / 3
                    ? (CGFloat(i) + CGFloat.random(in: 0.15...0.85)) / CGFloat(n)
                    : CGFloat.random(in: 0...1)
                let t = CGFloat.random(in: 0...1)                       // 0 top ... 1 bottom
                let p = CGPoint(x: (margin + x * (1 - 2 * margin)) * w,
                                y: (margin + t * (1 - 2 * margin)) * h)
                let grow = mode == .rain ? t : 1 - t
                let base = range.lowerBound + (range.upperBound - range.lowerBound) * grow
                let size = base * CGFloat.random(in: EmojiWandConfig.rainSizeJitter)

                // How much clear space this candidate has to its nearest
                // neighbour, relative to the gap it needs (>= 1 means clear).
                var room = CGFloat.greatestFiniteMagnitude
                for other in placed {
                    let needed = EmojiWandConfig.rainMinGap * (size + other.size) * w / 2
                    room = min(room, hypot(p.x - other.p.x, p.y - other.p.y) / needed)
                }
                if best == nil || room > best!.room { best = (p, size, room) }
                if room >= 1 { break }
            }
            if let best = best { stamp(at: best.p, size: best.size) }
        }
    }
}

// MARK: - Emoji bitmaps
//
// Each emoji is drawn once into a bitmap and then drawn from that, so the
// editor and the print bake use identical pixels (no per-render font lookup).

enum EmojiBitmapCache {
    private static let cache = NSCache<NSString, UIImage>()
    private static let side: CGFloat = 384

    static func image(for emoji: String) -> UIImage? {
        if let cached = cache.object(forKey: emoji as NSString) { return cached }
        let font = UIFont.systemFont(ofSize: side * 0.78)
        let attributed = NSAttributedString(string: emoji, attributes: [.font: font])
        let textSize = attributed.size()
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format)
        let image = renderer.image { _ in
            attributed.draw(at: CGPoint(x: (side - textSize.width) / 2, y: (side - textSize.height) / 2))
        }
        cache.setObject(image, forKey: emoji as NSString)
        return image
    }
}

// MARK: - Drawing (editor and print bake)

struct EmojiGroupsCanvas: View {
    let groups: [EmojiGroup]
    let canvasSize: CGSize
    // Editor only.
    var selectedID: UUID? = nil
    var moveOffset: CGSize = .zero
    var liveScale: CGFloat = 1

    var body: some View {
        Canvas { context, _ in
            var resolved: [String: GraphicsContext.ResolvedImage] = [:]
            for group in groups {
                let isSelected = group.id == selectedID
                let shift = isSelected ? moveOffset : .zero
                let extra = isSelected ? liveScale : 1
                let placements = group.layout(canvas: canvasSize, extraScale: extra, shift: shift)
                for (item, placed) in zip(group.items, placements) {
                    if resolved[item.emoji] == nil, let bitmap = EmojiBitmapCache.image(for: item.emoji) {
                        resolved[item.emoji] = context.resolve(Image(uiImage: bitmap))
                    }
                    guard let image = resolved[item.emoji] else { continue }
                    let p = placed.position
                    let s = placed.size
                    var c = context
                    c.translateBy(x: p.x, y: p.y)
                    c.rotate(by: .degrees(item.rotation))
                    c.draw(image, in: CGRect(x: -s / 2, y: -s / 2, width: s, height: s))
                }
                if isSelected {
                    let box = group.bounds(canvas: canvasSize, extraScale: extra, shift: shift).insetBy(dx: -6, dy: -6)
                    let path = Path(roundedRect: box, cornerRadius: 6)
                    context.stroke(path, with: .color(.white), style: StrokeStyle(lineWidth: 3))
                    context.stroke(path, with: .color(.accentColor), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                }
            }
        }
        .frame(width: canvasSize.width, height: canvasSize.height)
        .allowsHitTesting(false)
    }
}

// The editor's version: reads the draft's groups plus the live stroke and
// selection. Never takes touches (the wand layer does).
struct EmojiGroupsView: View {
    @ObservedObject var draft: PostcardDraft
    @ObservedObject var wand: EmojiWandState
    let canvasSize: CGSize

    var body: some View {
        EmojiGroupsCanvas(
            groups: draft.emojiGroups + (wand.liveGroup.map { [$0] } ?? []),
            canvasSize: canvasSize,
            selectedID: wand.isActive ? wand.selectedID : nil,
            moveOffset: wand.moveOffset,
            liveScale: wand.liveScale)
    }
}
