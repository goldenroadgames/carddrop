import SwiftUI
import Combine

// MARK: - Interaction layer (over the photo while the wand is open)
//
// Invisible; takes every touch on the canvas while the wand panel is open.
//  - Nothing selected: a touch makes rain or bubbles (across the image); a tap places a
//    single emoji (or, in rain/bubble, the whole effect), and a tap ON an existing
//    group selects it instead.
//  - A group selected: dragging it moves it, pinching anywhere resizes it, a
//    tap elsewhere deselects.

struct EmojiWandLayer: View {
    @ObservedObject var draft: PostcardDraft
    @ObservedObject var wand: EmojiWandState
    let canvasSize: CGSize

    @State private var dragStarted = false
    @State private var movingSelected = false
    // A second finger came down during this touch: it's a pinch, not a tap, so
    // lifting must not create or deselect anything.
    @State private var pinchedDuringTouch = false

    var body: some View {
        Color.clear
            .contentShape(Rectangle())
            .frame(width: canvasSize.width, height: canvasSize.height)
            .gesture(drag)
            .simultaneousGesture(pinch)
    }

    private var selectedGroup: EmojiGroup? {
        guard let id = wand.selectedID else { return nil }
        return draft.emojiGroups.first { $0.id == id }
    }

    private func topmostGroup(at point: CGPoint) -> EmojiGroup? {
        draft.emojiGroups.reversed().first { $0.hit(at: point, canvas: canvasSize) }
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if !dragStarted {
                    dragStarted = true
                    if let selected = selectedGroup {
                        movingSelected = selected.hit(at: value.startLocation, canvas: canvasSize)
                    }
                }
                if movingSelected {
                    // A single emoji is held inside the safe zone while moving.
                    wand.moveOffset = selectedGroup.map { $0.clampedMove(value.translation, canvas: canvasSize, classicBorder: draft.border == .whiteBorder) } ?? value.translation
                }
            }
            .onEnded { value in
                finish(value)
            }
    }

    private func finish(_ value: DragGesture.Value) {
        let wasMoving = movingSelected
        let wasPinch = pinchedDuringTouch
        dragStarted = false
        movingSelected = false
        pinchedDuringTouch = false
        wand.liveGroup = nil
        wand.moveOffset = .zero

        // A two-finger touch only ever resizes (see `pinch`); it never makes
        // a new group or changes the selection on lift.
        if wasPinch { return }

        let moved = hypot(value.translation.width, value.translation.height)
        let isTap = moved < EmojiWandConfig.tapMovementThreshold

        if wasMoving {
            guard !isTap, let id = wand.selectedID,
                  let i = draft.emojiGroups.firstIndex(where: { $0.id == id }) else { return }
            var group = draft.emojiGroups[i]
            let t = group.clampedMove(value.translation, canvas: canvasSize, classicBorder: draft.border == .whiteBorder)
            group.center.x = min(1, max(0, group.center.x + t.width / canvasSize.width))
            group.center.y = min(1, max(0, group.center.y + t.height / canvasSize.height))
            draft.emojiGroups[i] = group
            return
        }

        // Touched outside a selected group: a tap deselects, nothing else.
        if wand.selectedID != nil {
            if isTap { wand.selectedID = nil }
            return
        }

        if isTap {
            if let hit = topmostGroup(at: value.location) {
                wand.selectedID = hit.id
                return
            }
            if wand.mode == .single {
                var single = EmojiGroup.single(emoji: EmojiCatalog.resolve(wand.emoji), at: value.location,
                                               canvas: canvasSize, size: wand.singleSize)
                // Placed where tapped, but nudged in if it would cross the safe zone.
                let nudge = single.clampedMove(.zero, canvas: canvasSize, classicBorder: draft.border == .whiteBorder)
                single.center.x += nudge.width / canvasSize.width
                single.center.y += nudge.height / canvasSize.height
                draft.emojiGroups.append(single)
                return
            }
        }
        // Rain and bubbles are made on lift, from the touch alone (they fill
        // the image; where you touch and any drag don't matter).
        guard wand.mode != .single else { return }
        let builder = EmojiStrokeBuilder(mode: wand.mode, emoji: wand.emoji, canvas: canvasSize)
        builder.begin(at: value.startLocation)
        if let group = builder.group {
            // Only one rain or bubbles group on the card: a new one replaces it.
            draft.emojiGroups.removeAll { $0.kind != .single }
            draft.emojiGroups.append(group)
        }
    }

    private var pinch: some Gesture {
        MagnificationGesture()
            .onChanged { value in
                // Two fingers: never creates anything. With nothing selected
                // it picks up the rain / bubbles already on the card (if
                // any) and starts stretching it.
                pinchedDuringTouch = true
                if wand.selectedID == nil,
                   let effect = draft.emojiGroups.last(where: { $0.kind != .single }) {
                    wand.selectedID = effect.id
                }
                if let id = wand.selectedID {
                    // A single emoji stops growing at the safe zone.
                    let g = draft.emojiGroups.first { $0.id == id }
                    wand.liveScale = g.map { $0.clampedStretch(value, canvas: canvasSize, classicBorder: draft.border == .whiteBorder) } ?? value
                }
            }
            .onEnded { value in
                wand.liveScale = 1
                guard let id = wand.selectedID,
                      let i = draft.emojiGroups.firstIndex(where: { $0.id == id }) else { return }
                var group = draft.emojiGroups[i]
                let range = EmojiWandConfig.groupScaleRange
                group.scale = min(range.upperBound, max(range.lowerBound, group.scale * group.clampedStretch(value, canvas: canvasSize, classicBorder: draft.border == .whiteBorder)))
                draft.emojiGroups[i] = group
            }
    }
}

// MARK: - Control panel
//
// Sits in the bottom inset in place of the Caption/Greetings/Emoji/Invisible
// Ink buttons (the "Next" button below stays), so the photo above shrinks to
// fit and stays fully visible.

struct EmojiWandPanel: View {
    @ObservedObject var draft: PostcardDraft
    @ObservedObject var wand: EmojiWandState
    var onDone: () -> Void

    private var hint: String {
        if wand.selectedID != nil { return "Drag to move · Pinch to resize" }
        switch wand.mode {
        case .single: return "Tap the photo to place an emoji"
        case .rain:   return "Tap for rain · replaces any rain or bubbles"
        case .bubble: return "Tap for bubbles · replaces any rain or bubbles"
        }
    }

    var body: some View {
        VStack(spacing: 8) {
            Text(hint)
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(.brandBlue)

            // Two scrolling rows of the curated emoji.
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHGrid(rows: [GridItem(.fixed(40), spacing: 4), GridItem(.fixed(40), spacing: 4)], spacing: 4) {
                    ForEach(EmojiCatalog.all, id: \.self) { emoji in
                        Button {
                            wand.emoji = emoji
                        } label: {
                            Group {
                                if let label = EmojiCatalog.groupTileLabel(emoji) {
                                    // A group tile: a few of its members side by side.
                                    Text(label).font(.system(size: 13))
                                } else {
                                    Text(emoji).font(.system(size: 26))
                                }
                            }
                                .frame(width: 40, height: 40)
                                .background(wand.emoji == emoji ? Color.accentColor.opacity(0.25) : Color.clear)
                                .clipShape(Circle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 2)
            }
            .frame(height: 84)

            CompactSegmentedControl(
                options: EmojiWandMode.allCases.map(\.rawValue),
                selection: Binding(
                    get: { wand.mode.rawValue },
                    set: { wand.mode = EmojiWandMode(rawValue: $0) ?? .single }
                )
            )

            // Size of a single emoji: resizes the selected single emoji live;
            // with nothing selected it sets the size of the next one placed.
            // (Rain and bubbles size themselves; pinch stretches them.)
            HStack(spacing: 8) {
                Text("Size").font(.caption).foregroundColor(.secondary)
                Slider(
                    value: Binding(
                        get: { sizeSliderValue },
                        set: { setSizeSliderValue($0) }
                    ),
                    in: Double(EmojiWandConfig.singleSizeRange.lowerBound)...Double(EmojiWandConfig.singleSizeRange.upperBound)
                )
            }
            .frame(height: 32)
            .opacity(showSizeSlider ? 1 : 0)
            .allowsHitTesting(showSizeSlider)

            // Save, Undo, then the trash.
            HStack(spacing: 8) {
                Button("Save", action: onDone)
                    .savePill()

                // Removes the most recently added group.
                Button(action: undo) {
                    Image(systemName: "arrow.uturn.backward").foregroundColor(.accentColor)
                }
                .frame(width: 36, height: 36)
                .contentShape(Rectangle())
                .disabled(draft.emojiGroups.isEmpty)
                .opacity(draft.emojiGroups.isEmpty ? 0.4 : 1)

                Button(action: deleteSelected) {
                    Image(systemName: "trash").foregroundColor(.red)
                }
                .frame(width: 36, height: 36)
                .contentShape(Rectangle())
                .disabled(wand.selectedID == nil)
                .opacity(wand.selectedID == nil ? 0.4 : 1)

                Spacer()
            }
        }
        .padding(.horizontal)
        .padding(.top, 6)
    }

    // The selected group, when it is a single emoji.
    private var selectedSingleIndex: Int? {
        guard let id = wand.selectedID,
              let i = draft.emojiGroups.firstIndex(where: { $0.id == id }),
              draft.emojiGroups[i].kind == .single else { return nil }
        return i
    }

    private var showSizeSlider: Bool {
        selectedSingleIndex != nil || (wand.selectedID == nil && wand.mode == .single)
    }

    private var sizeSliderValue: Double {
        let range = EmojiWandConfig.singleSizeRange
        var value = wand.singleSize
        if let i = selectedSingleIndex {
            let group = draft.emojiGroups[i]
            value = (group.items.first?.size ?? value) * group.scale
        }
        return Double(min(range.upperBound, max(range.lowerBound, value)))
    }

    private func setSizeSliderValue(_ newValue: Double) {
        if let i = selectedSingleIndex {
            var group = draft.emojiGroups[i]
            guard !group.items.isEmpty, group.scale > 0 else { return }
            // The slider is the emoji's on-card size, so fold in any pinch scale.
            group.items[0].size = CGFloat(newValue) / group.scale
            draft.emojiGroups[i] = group
        } else {
            wand.singleSize = CGFloat(newValue)
        }
    }

    private func undo() {
        guard let last = draft.emojiGroups.last else { return }
        if wand.selectedID == last.id { wand.selectedID = nil }
        draft.emojiGroups.removeLast()
    }

    private func deleteSelected() {
        guard let id = wand.selectedID else { return }
        draft.emojiGroups.removeAll { $0.id == id }
        wand.selectedID = nil
    }
}
